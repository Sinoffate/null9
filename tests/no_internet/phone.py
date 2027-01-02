"""Issue 1121, with an Android emulator: its Wi-Fi reaches the server, but not the internet, and
mobile data has internet. The second person is a Linux app on this computer. Needs root."""

import argparse
import http.server
import json
import os
import re
import signal
import socket
import ssl
import subprocess
import sys
import tempfile
import threading
import time
from pathlib import Path

import home
import trial
from home import NAME, run
from trial import App, brief, now, show

PACKAGE = "io.github.sinoffate.null9"
PORT = 9100


def adb(*command, check=False):
    return run("adb", "shell", *command, check=check).strip()


class Here:
    """Everything stands on this computer, without a network of its own."""

    def __init__(self, folder):
        self.folder, self.running = folder, []

    def keep(self, place, *command, **options):
        log = (self.folder / f"{place}-{Path(str(command[0])).name}.log").open("a")
        process = subprocess.Popen(list(map(str, command)), stdin=subprocess.DEVNULL, stdout=log,
                                   stderr=log, **options)
        self.running.append(process)
        return process


def open_phone():
    orders = []

    class Answer(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            body = json.dumps(orders).encode()
            self.send_response(200)
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def log_message(self, *_):
            pass

    answers = http.server.ThreadingHTTPServer(("127.0.0.1", PORT), Answer)
    threading.Thread(target=answers.serve_forever, daemon=True).start()
    run("adb", "reverse", f"tcp:{PORT}", f"tcp:{PORT}")
    adb("am", "force-stop", PACKAGE)
    run("adb", "logcat", "-c", check=False)
    adb("monkey", "-p", PACKAGE, "-c", "android.intent.category.LAUNCHER", "1")
    process = subprocess.Popen(["adb", "logcat", "-v", "raw", "-s", "flutter"],
                               stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
                               errors="replace", start_new_session=True)
    return App("phone", process, lambda _: None), orders


def write(one, other, text, seconds=20):
    """How long a message takes, and how long by the clock of the one who reads it. The first
    trial went by that clock, and took a message that came before it was sent for none."""
    began = now()
    one.order("say", text=text)
    while now() < began + seconds * 1000:
        for line in list(other.said):
            if line.get("message") == text:
                return [line["t"] - began, line["own"] - began]
        time.sleep(0.02)
    return None


def names(address):
    """What the emulator hears about the server's name."""
    pid = Path("/tmp/names.pid")
    if pid.exists():
        os.kill(int(pid.read_text()), signal.SIGTERM)
        time.sleep(0.5)
    run("dnsmasq", "-C", "/dev/null", "--no-resolv", "--no-hosts", "--server=8.8.8.8",
        f"--address=/{NAME}/{address}", "--listen-address=127.0.0.77", "--bind-interfaces",
        f"--pid-file={pid}")


def asks():
    """What Null9 asks Android for, of all networks."""
    return sorted({
        re.sub(r" +", " ", found) for found in re.findall(
            r"NetworkRequest \[ (?:REQUEST|LISTEN) id=\d+, \[ Transports: \S*(?:WIFI|ETHERNET)[^\]]*",
            adb("dumpsys", "connectivity", "requests")) if PACKAGE in found})


def echo(folder, port):
    context = ssl.create_default_context(ssl.Purpose.CLIENT_AUTH)
    context.load_cert_chain(folder / "server.crt", folder / "server.key")
    listener = socket.create_server(("0.0.0.0", port))

    def serve():
        while True:
            plain, _ = listener.accept()
            try:
                with context.wrap_socket(plain, server_side=True) as secure:
                    while part := secure.recv(65536):
                        secure.sendall(part)
            except OSError:
                pass

    threading.Thread(target=serve, daemon=True).start()


class Wifi:
    """The Wi-Fi of the phone, and the address at home that only it leads to."""

    def __init__(self, address):
        links = [line.split()[1] for line in adb("ip", "-o", "-4", "addr").splitlines()]
        other = next(one for one in links if one not in ("lo", "wlan0"))
        self.rules = [
            rule for chain, way, end in (("INPUT", "-i", "-s"), ("OUTPUT", "-o", "-d"))
            for rule in ((chain, way, "wlan0", "-j", "DROP"),
                         (chain, way, "wlan0", end, address, "-j", "ACCEPT"),
                         (chain, way, other, end, address, "-j", "DROP"))]
        self.address = address

    def again(self):
        adb("svc", "wifi", "disable")
        time.sleep(4)
        adb("svc", "wifi", "enable")

    def cut(self):
        names(home.PUBLIC)
        for rule in self.rules:
            adb("iptables", "-I", *rule)
        self.again()

    def mend(self):
        names(self.address)
        for rule in self.rules:
            adb("iptables", "-D", *rule)
        self.again()


def networks():
    text = adb("dumpsys", "connectivity", "networks")
    return [f"{kind} checked={'VALIDATED' in rest.split('Uids')[0] and 'IS_VALIDATED' in rest}"
            for kind, rest in re.findall(r"ni\{(\w+)[^\n]*?Score\(([^\n]*)", text)]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("program", type=Path)
    parser.add_argument("null9_server", type=Path)
    parser.add_argument("caddy", type=Path)
    parser.add_argument("address", help="of this computer, as the emulator reaches it")
    parser.add_argument("--database", default=os.environ.get("DATABASE_URL"))
    parser.add_argument("--no-mobile", action="store_true", help="mobile data is off")
    options = parser.parse_args()
    options.proxy = options.part = None
    trial.inside = lambda _: ()
    sys.path[:0] = [str(trial.HERE.parent / "media"), str(trial.HERE.parent / "networks")]
    from moves import voices
    hosts = Path("/etc/hosts")
    usual = hosts.read_text()
    with tempfile.TemporaryDirectory(prefix="null9-phone-") as name:
        folder = Path(name)
        home.certificates(folder)
        here = Here(folder)
        apps = []
        try:
            run("adb", "root", check=False)
            run("adb", "wait-for-device")
            time.sleep(3)
            for right in ("RECORD_AUDIO", "POST_NOTIFICATIONS"):
                adb("pm", "grant", PACKAGE, f"android.permission.{right}")
            hosts.write_text(f"{usual}\n{options.address} {NAME}\n")
            names(options.address)
            wifi = Wifi(options.address)
            if options.no_mobile:
                adb("svc", "data", "disable")
            server = trial.Server(here, folder, options)
            people, channels = server.people(2)
            echo(folder, 8444)
            with voices(("pc", "phone")):
                computer = trial.open_app(here, folder, "pc", options)
                phone, orders = open_phone()
                phone.give = lambda all_orders: orders.__setitem__(slice(None), all_orders)
                apps = [computer, phone]
                for app in apps:
                    app.do("trust", certificate=(folder / "ca.crt").read_text())
                    person = people[apps.index(app)]
                    done = app.do("open", server=f"https://{NAME}", token=person["token"])
                    if not done["worked"]:
                        raise RuntimeError(f"{done} {app.other}")
                    app.do("select", channel=channels["text"])
                server.ask("PUT", "/home-network", server.token,
                           {"at": {"address": options.address, "port": 443}})
                time.sleep(1)
                show("the phone learned", phone.do("learned")["result"])
                show("join on the computer", brief(computer.do("join", channel=channels["voice"])))
                share = brief(computer.do("share"))
                show("share on the computer", share)

                def call(label):
                    result = {"join": brief(phone.do("join", channel=channels["voice"]))}
                    if result["join"]["worked"]:
                        time.sleep(5)
                        result |= {
                            "hears": phone.longest_gap("voice", now() - 3000, now()),
                            "is heard": computer.longest_gap("voice", now() - 3000, now()),
                            "route": phone.last("route")}
                        if share["worked"]:
                            result["watch"] = brief(phone.do(
                                "watch", channel=channels["voice"], who=people[0]["id"]))
                    result["message"] = [write(computer, phone, f"{label} 1"),
                                         write(phone, computer, f"{label} 2")]
                    show(label, result)

                def press(label):
                    pressed = phone.do("press")
                    show(label, {"found": pressed["result"], "ms": pressed["ms"],
                                 "connected": brief(phone.do("connected"))})

                def other(label):
                    show(label, brief(phone.do("fetch", url="https://example.com/")))

                call("with the internet")
                show("what Null9 asks for", asks())
                cut = now()
                wifi.cut()
                time.sleep(45)
                show("45 s after the cut", {
                    "networks": networks(), "connected": phone.last("connected"),
                    "phase": phone.last("phase"), "system": phone.last("system")})
                other("another server")
                press("the press")
                time.sleep(15)
                show("15 s after the press", {
                    "phase": phone.last("phase"), "notice": phone.last("notice"),
                    "hears": phone.longest_gap("voice", now() - 3000, now()),
                    "message": [write(computer, phone, "cut 1"), write(phone, computer, "cut 2")],
                    "what Null9 asks for": asks()})
                other("another server, while at home")
                phone.do("leave")
                time.sleep(2)
                call("a new call without it")
                show("32 MB there and back", phone.do(
                    "bulk", url=f"https://{NAME}:8444/", at=f"{options.address}:8444",
                    megabytes=32))

                # Android's own word for a phone that lies there for a while.
                show("for a minute more", {
                    "from": (began := now()), "slept": time.sleep(60),
                    "hears": phone.longest_gap("voice", began, now()),
                    "is heard": computer.longest_gap("voice", began, now()),
                    "connected": phone.since("connected", began),
                    "message": [write(computer, phone, "late 1"), write(phone, computer, "late 2")]})

                # As after a start, with what the app kept.
                phone.do("leave")
                phone.do("close")
                time.sleep(1)
                show("after closing, Null9 asks for", asks())
                phone.do("open", server=f"https://{NAME}", token=people[1]["token"])
                press("a start without it, and the press")
                phone.do("select", channel=channels["text"])
                show("messages", [write(computer, phone, "start 1"),
                                  write(phone, computer, "start 2")])

                # Someone else at an address.
                for which, port in (("selfmade", 8445), ("other", 8446)):
                    log = folder / f"rogue-{which}.txt"
                    here.keep("rogue", sys.executable, trial.HERE / "rogue.py",
                              folder / f"{which}.crt", folder / f"{which}.key", log, port)
                    time.sleep(1)
                    done = phone.do("press", at=f"{options.address}:{port}")
                    asked = phone.do("ask")
                    time.sleep(1)
                    show(f"a device with the certificate '{which}'", {
                        "the app says": done["result"], "a request": brief(asked),
                        "it got": log.read_text()})
                show("Null9 asks for", asks())
                done = phone.do("press", at=f"{options.address}:443")
                show("the press again", done["result"])

                wifi.mend()
                time.sleep(50)
                show("50 s after it is back", {
                    "networks": networks(), "step": phone.last("step"),
                    "connected": phone.last("connected"), "what Null9 asks for": asks(),
                    "message": [write(computer, phone, "back 1"), write(phone, computer, "back 2")]})

                wifi.cut()
                time.sleep(45)
                press("cut again, and the press")
                show("asks for", asks())
                adb("am", "force-stop", PACKAGE)
                time.sleep(2)
                show("after the app ended, it asks for", asks())
                show("all", now() - cut)
        finally:
            hosts.write_text(usual)
            for app in apps:
                print(app.name, *app.other[-25:], sep="\n")
                try:
                    os.killpg(app.process.pid, signal.SIGTERM)
                except ProcessLookupError:
                    pass
            print(adb("logcat", "-d", "-s", "AndroidRuntime")[-3000:])
            for process in here.running:
                process.kill()


if __name__ == "__main__":
    main()
