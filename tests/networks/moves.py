"""Moves a person in a call from one network to another, and measures what is gone meanwhile."""

import argparse
import array
import contextlib
import json
import os
import secrets
import signal
import subprocess
import sys
import tempfile
import threading
import time
import wave
from pathlib import Path

import yaml
from callbench import downloads
from callbench.server import SHIPPED_CONFIG, binary

import gaps
from systems import Computer, Phone, environment_for, run

HERE = Path(__file__).resolve().parent
SPEECH = (
    "https://raw.githubusercontent.com/google/visqol/a1598b143e73441b19d7ca054f55cd8f920565bf/"
    "testdata/clean_speech/CA01_01.wav",
    "9d150f092cd14a98c2ae2ff8ca8e5bc9445e245a95db5074ca75103bad61ae16",
)
MARK = "NETWORKS "


class App:
    """One of the two programs, and everything it says."""

    def __init__(self, name, process):
        self.name, self.process = name, process
        self.said, self.ahead, self.other = [], 0, []
        threading.Thread(target=self._read, daemon=True).start()

    def _read(self):
        for line in self.process.stdout:
            _, mark, text = line.partition(MARK)
            if not mark:
                self.other = [*self.other[-30:], line.rstrip()]
                continue
            try:
                said = json.loads(text)
            except ValueError:
                continue
            self.ahead = said.get("ahead", self.ahead)
            self.said.append({**said, "t": said["t"] - self.ahead})
            if "problem" in said:
                print(f"{self.name}: {said['problem']}", file=sys.stderr)

    def end(self):
        # The program runs inside a screen of its own, so this ends both.
        with contextlib.suppress(ProcessLookupError):
            os.killpg(self.process.pid, signal.SIGTERM)

    def wait(self, what, wanted=bool, seconds=90):
        end = time.time() + seconds
        while time.time() < end:
            for line in reversed(list(self.said)):
                if what in line and wanted(line[what]):
                    return line[what]
            if self.process.poll() is not None:
                break
            time.sleep(0.1)
        raise RuntimeError(f"{self.name} never said {what}:\n" + "\n".join(self.other))


@contextlib.contextmanager
def started(*command, **options):
    process = subprocess.Popen(command, stdin=subprocess.DEVNULL, **options)
    try:
        yield process
    finally:
        process.terminate()
        with contextlib.suppress(subprocess.TimeoutExpired):
            process.wait(5)
        process.kill()


@contextlib.contextmanager
def voices():
    """A speaker for each program, and a microphone that hears someone talk all the time.

    The one who moves talks backwards. With the same words on both sides, each app would take
    the other's for an echo and remove them."""
    with wave.open(str(downloads.fetch(*SPEECH))) as file:
        channels, sound = file.getnchannels(), file.readframes(file.getnframes())
    samples = array.array("h", sound)[::channels]
    modules, players = [], []

    def play(player, sound):
        with contextlib.suppress(OSError):
            while True:
                player.stdin.write(sound)

    try:
        # The emulator of a phone needs its own before it starts.
        there = run("pactl", "list", "short", "sinks").split()
        for name, heard in (("stays", samples), ("moves", samples[::-1])):
            for sink in {name, f"{name}-voice"}.difference(there):
                modules.append(run(
                    "pactl", "load-module", "module-null-sink", f"sink_name={sink}").strip())
            player = subprocess.Popen(
                ["pacat", "-d", f"{name}-voice", "--raw", "--rate=48000", "--channels=1",
                 "--format=s16le", "--latency-msec=30"], stdin=subprocess.PIPE)
            players.append(player)
            threading.Thread(target=play, args=(player, heard.tobytes()), daemon=True).start()
        yield
    finally:
        for player in players:
            player.kill()
        for module in modules:
            run("pactl", "unload-module", module, check=False)


@contextlib.contextmanager
def servers(folder, system, null9_server):
    """A Null9 server and a media server with our settings, behind encrypted addresses."""
    inside, address = system.inside(system.HOST), system.SERVER
    config = yaml.safe_load(SHIPPED_CONFIG.read_text(encoding="utf-8"))
    config["rtc"].update(node_ip=address, ips={"includes": [f"{address}/32"]})
    if "PACKETS" in os.environ:  # TRIAL
        config["logging"] = {"level": "debug", "pion_level": "debug"}
    (folder / "livekit.yaml").write_text(yaml.safe_dump(config))
    (folder / "livekit-server").write_bytes(binary())
    (folder / "livekit-server").chmod(0o700)
    run("openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "2",
        "-keyout", str(folder / "tls"), "-out", str(folder / "tls.crt"), "-subj", "/CN=test",
        "-addext", f"subjectAltName=IP:{address}")
    key, secret, password = "trial", secrets.token_hex(24), secrets.token_hex(12)
    environment = {
        **os.environ, "NULL9_LISTEN": "127.0.0.1:8080",
        "NULL9_CALL_SIGNING_KEY": secrets.token_hex(32), "LIVEKIT_URL": "http://127.0.0.1:7880",
        "LIVEKIT_PUBLIC_URL": f"wss://{address}:7443", "LIVEKIT_API_KEY": key,
        "LIVEKIT_API_SECRET": secret,
    }
    subprocess.run([*inside, null9_server, "create-admin", "ann"], input=f"{password}\n",
                   env=environment, text=True, check=True, capture_output=True)
    logs = {name: (folder / f"{name}.log").open("w") for name in ("null9", "livekit")}
    with (
        started(*inside, folder / "livekit-server", "--config", folder / "livekit.yaml",
                env={**os.environ, "LIVEKIT_KEYS": f"{key}: {secret}"},
                stdout=logs["livekit"], stderr=logs["livekit"]),
        started(*inside, null9_server, env=environment, stdout=logs["null9"],
                stderr=logs["null9"]),
        started(*inside, sys.executable, HERE / "tunnel.py", folder / "tls.crt", folder / "tls",
                address, "8443=8080", "7443=7880"),
    ):
        time.sleep(3)
        # TRIAL
        sniff = subprocess.Popen([*inside, "sh", "-c", "tcpdump -i any -nn -tt -l -s 80 'udp and not port 53' > $PACKETS 2>/dev/null"], start_new_session=True) if "PACKETS" in os.environ else None
        yield {"server": f"https://{address}:8443",
               "certificate": (folder / "tls.crt").read_text()}, password
        if sniff:
            subprocess.run(["cp", folder / "livekit.log", "/tmp/media.log"])
            os.killpg(sniff.pid, 15)


def measure(stays, moves, whispers, began, new, watched, silent=False):
    """What one move did that began then, and was done at `new`.

    A phone has no speech in its microphone, so there are more than 400 ms between two
    packets from it."""
    end = new + watched * 1000
    sounds = {
        "others hear them": (stays, "whisper" if whispers else "voice"),
        "they hear others": (moves, "voice"),
        "stream": (moves, "picture"),
    }
    result = {}
    for name, (app, what) in sounds.items():
        said = list(app.said)
        short = gaps.SILENT if silent and app is stays else gaps.SHORT
        found = gaps.gaps(gaps.arrivals(said, what), began, end, short)
        result[name] = {
            "gap": sum(b - a for a, b in found),
            "back": max(0, max((b for _, b in found), default=new) - new),
            "gaps": len(found),
        }
    said = list(moves.said)
    named = gaps.first_after(said, "network", began, lambda now: now and "none" not in now)
    phases = [line["phase"] for line in said if "phase" in line and began <= line["t"] <= end]
    messages = next(
        (line["t"] for line in said if line.get("messages") and began < line["t"] <= end), None
    )
    return {
        **result,
        "named": None if named is None else named - began,
        "messages": None if messages is None else messages - new,
        "reconnected": "reconnecting" in phases,
        "route": gaps.value_at(said, "route", end),
        "new code": gaps.value_at(said, "code", began) != gaps.value_at(said, "code", end),
        "others saw them leave": any(
            "people" in line and line["people"] < 2 and began <= line["t"] <= end
            for line in list(stays.said)
        ),
    }


def move(system, to, options):
    """Changes the network. Gives when that began, and when the last part of it was done.

    Away from home the Wi-Fi is simply gone. Coming back, a phone can have both for a while."""
    other = "mobile" if to == "wifi" else "wifi"
    began = time.time()
    if options.pause:
        system.turn(other, False)
        system.name("none")
        time.sleep(options.pause)
        system.turn(to, True)
        system.name(to)
    elif to == "wifi":
        system.turn("wifi", True)
        system.name("wifi")
        time.sleep(options.linger)
        system.turn("mobile", False)
    else:
        if options.fade:
            system.lose_all("wifi", True)
            time.sleep(options.fade)
        system.turn("wifi", False)
        system.name("mobile")
        if options.fade:
            system.lose_all("wifi", False)
    return began, time.time()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("program", type=Path, help="network_moves.dart, built for this computer")
    parser.add_argument("null9_server", type=Path)
    parser.add_argument("--moves", type=int, default=2, help="how often, each way")
    parser.add_argument("--watch", type=int, default=25, help="seconds to look at after each")
    parser.add_argument("--pause", type=float, default=0, help="seconds without any network")
    parser.add_argument("--linger", type=float, default=0,
                        help="seconds that mobile data stays once the Wi-Fi is back")
    parser.add_argument("--fade", type=float, default=0,
                        help="seconds in which the Wi-Fi loses everything before it is gone")
    parser.add_argument("--whispers", action="store_true", help="whisper instead of talking")
    parser.add_argument("--untold", action="store_true", help="the system names no network")
    parser.add_argument("--wait", action="store_true",
                        help="wait until the old connection fails, as Null9 did at first")
    parser.add_argument("--no-delay", action="store_true",
                        help="for a kernel that can't make a network slower")
    parser.add_argument("--phone", metavar="ADDRESS",
                        help="move an Android phone, which reaches this computer at ADDRESS")
    parser.add_argument("--save", type=Path, help="keep everything that was said in this file")
    options = parser.parse_args()
    results = []
    with tempfile.TemporaryDirectory(prefix="null9-networks-") as name:
        folder = Path(name)
        system = (Phone(options.phone) if options.phone
                  else Computer(folder, options.program, not options.untold,
                                not options.no_delay))
        system.start()
        try:
            with voices(), servers(folder, system, options.null9_server) as (plan, password):
                (folder / "stays.json").write_text(json.dumps({**plan, "stays": True,
                    "server": "http://127.0.0.1:8080"}))
                stays = App("stays", subprocess.Popen(
                    [*system.inside(system.HOST), "xvfb-run", "-a", "-s", "-screen 0 640x360x24",
                     options.program],
                    env={**environment_for(folder, "stays"), "NULL9_PASSWORD": password,
                         "NULL9_SERVER": "127.0.0.1:8080",
                         "NULL9_NETWORKS": str(folder / "stays.json")},
                    stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace",
                    start_new_session=True))
                moves = App("moves", system.open(
                    {**plan, "others": stays.wait("others"), "whispers": options.whispers,
                     "wait": options.wait}, environment_for(folder, "moves")))
                try:
                    stays.wait("whisper" if options.whispers else "voice")
                    moves.wait("voice")
                    moves.wait("picture")
                    time.sleep(10)
                    if options.pause:
                        system.turn("mobile", False)
                    for turn in range(options.moves * 2):
                        to = ("mobile", "wifi")[turn % 2]
                        quiet = round(time.time() * 1000)
                        before = measure(stays, moves, options.whispers, quiet - 8000, quiet, 0,
                                         bool(options.phone))
                        began, new = move(system, to, options)
                        time.sleep(options.watch + 1)
                        result = {
                            "to": to,
                            **measure(stays, moves, options.whispers, round(began * 1000),
                                      round(new * 1000), options.watch, bool(options.phone)),
                            "before": max(before[one]["gap"] for one in
                                          ("others hear them", "they hear others", "stream")),
                        }
                        results.append(result)
                        print(json.dumps(result), flush=True)
                        if to == "wifi" and not options.pause:
                            system.turn("mobile", True)
                            time.sleep(3)
                finally:
                    if options.save:
                        options.save.write_text(json.dumps(
                            {"stays": stays.said, "moves": moves.said, "results": results}))
                    for app in (stays, moves):
                        app.end()
        finally:
            system.stop()
    show(results)


def show(results):
    for to in ("mobile", "wifi"):
        those = [one for one in results if one["to"] == to]
        if not those:
            continue
        print(f"\nTo {to}, {len(those)} times. Half and nine of ten are at most, in ms:")
        for name in ("others hear them", "they hear others", "stream"):
            for what in ("gap", "back"):
                values = [one[name][what] for one in those]
                print(f"  {name}, {what}: {gaps.share(values, 50)}, {gaps.share(values, 90)}, "
                      f"longest {max(values)}")


if __name__ == "__main__":
    main()
