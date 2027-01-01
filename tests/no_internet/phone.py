"""The trial with an Android emulator: its Wi-Fi reaches the server, but not the internet, and
mobile data has internet. The second person is a Linux app on this computer. Needs root."""

import argparse
import http.server
import json
import os
import signal
import subprocess
import sys
import tempfile
import threading
import time
from pathlib import Path

import home
import trial
from home import NAME, run
from trial import App, brief, now, show, tries, write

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


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("program", type=Path)
    parser.add_argument("null9_server", type=Path)
    parser.add_argument("caddy", type=Path)
    parser.add_argument("address", help="of this computer, as the emulator reaches it")
    parser.add_argument("--database", default=os.environ.get("DATABASE_URL"))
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
            # The name leads to the home's public address, where nobody answers now.
            hosts.write_text(f"{usual}\n{options.address} {NAME}\n")
            server = trial.Server(here, folder, options)
            people, channels = server.people(2)
            with voices(("pc", "phone")):
                computer = trial.open_app(here, folder, "pc", options)
                phone, orders = open_phone()
                phone.give = lambda all_orders: orders.__setitem__(slice(None), all_orders)
                apps = [computer, phone]
                certificate = (folder / "ca.crt").read_text()
                for app in apps:
                    app.do("trust", certificate=certificate)
                done = computer.do("open", server=f"https://{NAME}", token=people[0]["token"])
                print("computer", done, flush=True)
                computer.do("select", channel=channels["text"])
                show("join on the computer", brief(computer.do("join", channel=channels["voice"])))
                share = brief(computer.do("share"))
                show("share on the computer", share)
                phone.do("home", name=NAME, address=options.address, port=443)
                show("the phone's networks", phone.do("bind", how="state")["result"])

                # Wi-Fi leads only to the server, and mobile data everywhere else.
                links = adb("ip", "-o", "-4", "addr").splitlines()
                print(*links, sep="\n")
                wifi = "wlan0"
                other = next(line.split()[1] for line in links
                             if line.split()[1] not in ("lo", wifi) and "10.0.2." in line
                             or line.split()[1].startswith("rmnet"))
                for chain, way, end in (("INPUT", "-i", "-s"), ("OUTPUT", "-o", "-d")):
                    adb("iptables", "-I", chain, way, wifi, "-j", "DROP")
                    adb("iptables", "-I", chain, way, wifi, end, options.address, "-j", "ACCEPT")
                    adb("iptables", "-I", chain, way, other, end, options.address, "-j", "DROP")
                adb("svc", "wifi", "disable")
                time.sleep(4)
                adb("svc", "wifi", "enable")
                time.sleep(45)
                show("the phone's networks, with Wi-Fi without internet",
                     phone.do("bind", how="state")["result"])
                print(adb("dumpsys", "connectivity", "networks")[:1500])

                def attempt(label):
                    began = now()
                    done = phone.do("open", server=f"https://{NAME}", token=people[1]["token"])
                    result = {"open": brief(done)}
                    if done["worked"]:
                        phone.do("select", channel=channels["text"])
                        result["message"] = [write(computer, phone, f"{label} 1"),
                                             write(phone, computer, f"{label} 2")]
                        joined = phone.do("join", channel=channels["voice"])
                        result["join"] = brief(joined)
                        if joined["worked"]:
                            time.sleep(4)
                            result["hears"] = phone.longest_gap("voice", now() - 3000, now())
                            result["is heard"] = computer.longest_gap("voice", now() - 3000, now())
                            result["route"] = phone.last("route")
                            if share["worked"]:
                                result["watch"] = brief(phone.do(
                                    "watch", channel=channels["voice"], who=people[0]["id"]))
                    result["tries"] = tries(phone, began)
                    show(label, result)
                    return result

                attempt("as today")
                show("asked for the Wi-Fi", phone.do("bind", how="ask")["result"])
                phone.do("leave")
                attempt("only asked for the Wi-Fi")
                phone.do("leave")
                show("bound", phone.do("bind", how="bind")["result"])
                attempt("bound to the Wi-Fi")
                show("another server over mobile data, while bound",
                     brief(phone.do("look up", name="example.com")))
                show("let go", phone.do("bind", how="unbind")["result"])
                show("another server, let go", brief(phone.do("look up", name="example.com")))
                let_go = now()
                time.sleep(30)
                show("30 s after letting go, the call goes on", {
                    "hears": phone.longest_gap("voice", let_go, now() - 200),
                    "is heard": computer.longest_gap("voice", let_go, now() - 200),
                    "phase": phone.last("phase"), "connected": phone.last("connected"),
                    "route": phone.last("route"),
                    "message": [write(computer, phone, "free 1"), write(phone, computer, "free 2")],
                    "tries": tries(phone, let_go)})
        finally:
            hosts.write_text(usual)
            for app in apps:
                print(app.name, *app.other[-15:], sep="\n")
                try:
                    os.killpg(app.process.pid, signal.SIGTERM)
                except ProcessLookupError:
                    pass
            for process in here.running:
                process.kill()


if __name__ == "__main__":
    main()
