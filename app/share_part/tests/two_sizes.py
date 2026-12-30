#!/usr/bin/env python3
"""TRIAL ONLY (#627): one host, one media server and viewers, each behind a network of its own.

Needs root, for the networks. Prints one JSON object with what each saw.
"""

import argparse
import base64
import hashlib
import hmac
import json
import os
import signal
import subprocess
import threading
import time

ROOM = "trial"
NAME = "user:session:share"
KEY = "01" * 32
SERVER = "10.99.0.1"


def token(name, **grants):
    part = lambda data: base64.urlsafe_b64encode(json.dumps(data).encode()).rstrip(b"=")
    video = {"roomJoin": True, "room": ROOM, **grants}
    body = part({"alg": "HS256", "typ": "JWT"}) + b"." + part(
        {"iss": "devkey", "sub": name, "nbf": int(time.time()) - 60, "exp": int(time.time()) + 7200, "video": video}
    )
    sign = hmac.new(b"secret", body, hashlib.sha256).digest()
    return (body + b"." + base64.urlsafe_b64encode(sign).rstrip(b"=")).decode()


def run(*command):
    subprocess.run(command, check=True)


class Network:
    """A computer of its own on the switch of the media server."""

    def __init__(self, name, number):
        self.name, self.port = name, f"p{number}"
        subprocess.run(["ip", "netns", "del", name], stderr=subprocess.DEVNULL)
        run("ip", "netns", "add", name)
        run("ip", "link", "add", self.port, "type", "veth", "peer", "name", "eth0", "netns", name)
        run("ip", "link", "set", self.port, "master", "sw0", "up")
        run("ip", "-n", name, "addr", "add", f"10.99.0.{number + 10}/24", "dev", "eth0")
        run("ip", "-n", name, "link", "set", "eth0", "up")
        run("ip", "-n", name, "link", "set", "lo", "up")

    def limit(self, mbps, upload=False):
        """What it receives, or sends. Nothing takes the limit away."""
        where = ["ip", "netns", "exec", self.name] if upload else []
        device = "eth0" if upload else self.port
        subprocess.run([*where, "tc", "qdisc", "del", "dev", device, "root"], stderr=subprocess.DEVNULL)
        if mbps:
            run(*where, "tc", "qdisc", "add", "dev", device, "root", "tbf",
                "rate", f"{mbps}mbit", "burst", "20k", "latency", "150ms")

    def start(self, command, env=None):
        return subprocess.Popen(
            ["ip", "netns", "exec", self.name, *command], stdin=subprocess.PIPE,
            stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, env={**os.environ, **(env or {})})


def collect(stream, into):
    def read():
        for line in stream:
            try:
                into.append({"at": time.time(), **json.loads(line)})
            except ValueError:
                into.append({"at": time.time(), "text": line.strip()})
    threading.Thread(target=read, daemon=True).start()


def collect_text(stream, into):
    threading.Thread(target=lambda: into.append(stream.read()), daemon=True).start()


class Host:
    def __init__(self, network, programs, limits, env, out):
        self.process = network.start([f"{programs}/two_sizes_host"], {**env, "TRIAL_STATS": out})
        self.stats, self.reports, self.n = [], [], 0
        self.lock = threading.Lock()
        collect(self.process.stderr, self.stats)
        collect(self.process.stdout, self.reports)
        self.say({"start": {"name": NAME, "cursor": True, "limits": limits}})
        self.wait_for("chosen")
        self.say({"key": {"slot": 0, "key": KEY}})
        grants = dict(canPublish=True, canSubscribe=False, canPublishData=False, canPublishSources=["screen_share"])
        self.say({"connect": {"address": f"ws://{SERVER}:7880", "token": token(NAME, **grants), "track": "watch:group"}})
        self.say({"use": {"slot": 0}})
        threading.Thread(target=self.beat, daemon=True).start()
        self.wait_for("encrypted")

    def say(self, what):
        with self.lock:
            self.n += 1
            self.process.stdin.write(json.dumps({"n": self.n, "do": what}) + "\n")
            self.process.stdin.flush()

    def beat(self):
        while self.process.poll() is None:
            try:
                self.say("alive")
            except OSError:
                return
            time.sleep(1)

    def wait_for(self, what):
        end = time.time() + 20
        while not any(report.get("is") == what for report in self.reports):
            if time.time() > end or self.process.poll() is not None:
                raise SystemExit(f"no {what}: {self.reports[-5:]} {self.stats[-5:]}")
            time.sleep(0.05)

    def cpu(self):
        # `ip netns exec` becomes the program, so this is its own number.
        fields = open(f"/proc/{self.process.pid}/stat").read().rsplit(")", 1)[1].split()
        return (int(fields[11]) + int(fields[12])) / os.sysconf("SC_CLK_TCK")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--programs", required=True)
    parser.add_argument("--server", default=os.environ.get("LIVEKIT_SERVER", "livekit-server"))
    parser.add_argument("--films", required=True)
    parser.add_argument("--card", action="store_true", help="frames that are encoded already")
    parser.add_argument("--light", type=int, default=0, help="lines of the second size")
    parser.add_argument("--light-kbps", type=int, default=1200)
    parser.add_argument("--kbps", type=int, default=8000)
    parser.add_argument("--frames", type=int, default=30)
    parser.add_argument("--viewers", type=int, default=3)
    parser.add_argument("--plan", default="", help="such as '10:v3=3,30:v3=0,40:host=5,45:v1:low'")
    parser.add_argument("--seconds", type=int, default=45)
    parser.add_argument("--server-side", action="store_true", help="the server's newer way to find congestion")
    parser.add_argument("--nonces", metavar="CLIENT", help="read the nonces with this copy of LiveKit's web client")
    parser.add_argument("--out", required=True)
    options = parser.parse_args()

    subprocess.run(["ip", "link", "del", "sw0"], stderr=subprocess.DEVNULL)
    run("ip", "link", "add", "sw0", "type", "bridge")
    run("ip", "addr", "add", f"{SERVER}/24", "dev", "sw0")
    run("ip", "link", "set", "sw0", "up")
    names = ["host", *(f"v{i + 1}" for i in range(options.viewers))]
    networks = {name: Network(name, i) for i, name in enumerate(names)}

    config = ("rtc:\n  tcp_port: 7881\n  udp_port: 7882\n  use_external_ip: false\n  allow_tcp_fallback: false\n"
              + ("  congestion_control: {enabled: true, use_send_side_bwe: true}\n" if options.server_side else "") +
              "room: {enabled_codecs: [{mime: audio/opus}, {mime: video/vp8}, {mime: video/h264}, {mime: video/rtx}]}\n"
              "logging: {level: debug}\n")
    open(options.out + ".host", "w").close()
    log = open(options.out + ".server.log", "w")
    server = subprocess.Popen(
        [options.server, "--dev", "--bind", SERVER, "--node-ip", SERVER, "--config-body", config],
        stdout=log, stderr=log)
    time.sleep(2)
    limits = {"frame_rate": options.frames, "height": None, "kbps": options.kbps}
    if options.light:
        limits["light"] = {"height": options.light, "kbps": options.light_kbps}
    films = options.films
    if options.card:
        env = {"SHARP": f"{films}/sharp.h264", "SHARP_SIZE": "1920x1080"}
        if options.light:
            env |= {"LIGHT": f"{films}/l{options.light}.h264", "LIGHT_SIZE": f"{options.light * 16 // 9}x{options.light}"}
    else:
        env = {"FILM": f"{films}/film.yuv", "FILM_SIZE": "1920x1080"}
    viewers, seen = {}, {}
    host = None
    try:
        def join(name):
            grants = dict(canPublish=False, canSubscribe=True)
            viewers[name] = networks[name].start(
                [f"{options.programs}/two_sizes_viewer", f"ws://{SERVER}:7880", token(name, **grants), NAME, KEY])
            seen[name] = []
            collect(viewers[name].stdout, seen[name])
            collect(viewers[name].stderr, seen.setdefault(name + ".err", []))
        for name in names[1:]:
            if f":{name}:join" not in options.plan:
                join(name)
        time.sleep(1)
        host = Host(networks["host"], options.programs, limits, env, options.out + ".host")
        start = time.time()
        marks = []
        if options.nonces:
            script = os.path.join(os.path.dirname(os.path.abspath(__file__)), "two_sizes_nonces.js")
            tokens = [token(name, canPublish=False, canSubscribe=True) for name in ("browser1", "browser2")]
            reader = networks["v1"].start(
                ["node", script, f"ws://{SERVER}:7880", *tokens, options.nonces, str(options.seconds - 12)])
            collect(reader.stderr, seen.setdefault("reader.err", []))
            nonces = []
            collect_text(reader.stdout, nonces)
        steps = sorted((float(step.split(":", 1)[0]), step.split(":", 1)[1]) for step in options.plan.split(",") if step)
        cpu = []
        while time.time() < start + options.seconds:
            while steps and time.time() >= start + steps[0][0]:
                what = steps.pop(0)[1]
                marks.append({"at": time.time() - start, "did": what})
                if "=" in what:
                    name, mbps = what.split("=")
                    networks[name].limit(float(mbps), upload=name == "host")
                else:
                    name, command = what.split(":")
                    if command == "join":
                        join(name)
                        continue
                    viewers[name].stdin.write(command + "\n")
                    viewers[name].stdin.flush()
            cpu.append((time.time() - start, host.cpu()))
            time.sleep(0.25)
        host.stats += [json.loads(line) for line in open(options.out + ".host") if line.endswith("}\n")]
        result = {"start": start, "marks": marks, "cpu": cpu, "host": host.stats, "reports": host.reports, "seen": seen,
                  "options": vars(options)}
        if options.nonces:
            if not "".join(nonces):
                raise SystemExit(f"no nonces: {seen['reader.err']}")
            result["nonces"] = json.loads("".join(nonces))
        with open(options.out, "w") as file:
            json.dump(result, file)
    finally:
        for process in [*viewers.values(), *([host.process] if host else []), server]:
            process.send_signal(signal.SIGTERM)
        for process in [*viewers.values(), *([host.process] if host else []), server]:
            try:
                process.wait(5)
            except subprocess.TimeoutExpired:
                process.kill()
        for name in names:
            run("ip", "netns", "del", name)
        run("ip", "link", "del", "sw0")


main()
