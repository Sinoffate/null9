"""The device that moves: this computer in a test network, or an Android phone over adb."""

import contextlib
import http.server
import json
import os
import re
import subprocess
import threading
import time


def run(*command, check=True):
    done = subprocess.run(command, capture_output=True, text=True)
    if check and done.returncode:
        raise RuntimeError(f"{' '.join(command)}: {done.stderr.strip()}")
    return done.stdout


class Computer:
    """Two networks between namespaces, each behind a router of its own, as at home and with a
    phone's provider. Needs root."""

    SERVER = "203.0.113.1"
    HOST, DEVICE = "null9-server", "null9-device"
    # Name, device's network, network to the server, one way in ms, and its place among routes.
    NETWORKS = {
        "wifi": ("wlan0", "192.168.50", "198.51.100", 5, 100),
        "mobile": ("wwan0", "100.64.7", "192.0.2", 25, 200),
    }

    def __init__(self, folder, program, told, delays):
        self.delays = delays
        self.program = program
        self.named = folder / "network"
        self.told = told

    def inside(self, name):
        return ("ip", "netns", "exec", name)

    def start(self):
        self.stop()
        for name in (self.HOST, self.DEVICE):
            run("ip", "netns", "add", name)
            run("ip", "-n", name, "link", "set", "lo", "up")
        run("ip", "-n", self.HOST, "link", "add", "public", "type", "bridge")
        run("ip", "-n", self.HOST, "addr", "add", f"{self.SERVER}/32", "dev", "public")
        run("ip", "-n", self.HOST, "link", "set", "public", "up")
        for kind, (link, device, outside, delay, place) in self.NETWORKS.items():
            router = f"null9-{kind}"
            run("ip", "netns", "add", router)
            run("ip", "-n", router, "link", "set", "lo", "up")
            run("ip", "link", "add", link, "netns", self.DEVICE, "type", "veth",
                "peer", "name", "in", "netns", router)
            run("ip", "link", "add", "out", "netns", router, "type", "veth",
                "peer", "name", kind, "netns", self.HOST)
            for space, one, address in (
                (router, "in", f"{device}.1/24"), (router, "out", f"{outside}.2/24"),
                (self.HOST, kind, f"{outside}.1/24"), (self.DEVICE, link, f"{device}.2/24"),
            ):
                run("ip", "-n", space, "addr", "add", address, "dev", one)
                run("ip", "-n", space, "link", "set", one, "up")
            run("ip", "-n", router, "route", "add", "default", "via", f"{outside}.1")
            run(*self.inside(router), "sysctl", "-qw", "net.ipv4.ip_forward=1")
            run(*self.inside(router), "iptables", "-t", "nat", "-A", "POSTROUTING",
                "-o", "out", "-j", "MASQUERADE")
            if self.delays:
                for one in ("in", "out"):
                    run("tc", "-n", router, "qdisc", "add", "dev", one, "root", "netem",
                        "delay", f"{delay}ms", "limit", "10000")
            # What is sent from an address leaves through its network, as on a phone.
            run("ip", "-n", self.DEVICE, "rule", "add", "from", f"{device}.2", "table", str(place))
            self._routes(kind)
        self.named.write_text("wifi")

    def _routes(self, kind):
        link, device, _, _, place = self.NETWORKS[kind]
        for table in (["metric", str(place)], ["table", str(place)]):
            run("ip", "-n", self.DEVICE, "route", "replace", "default", "via", f"{device}.1",
                "dev", link, *table)

    def turn(self, kind, on):
        run("ip", "-n", self.DEVICE, "link", "set", self.NETWORKS[kind][0], "up" if on else "down")
        if on:
            self._routes(kind)

    def lose_all(self, kind, lost):
        run(*self.inside(f"null9-{kind}"), "iptables", "-I" if lost else "-D", "FORWARD",
            "-j", "DROP")

    def name(self, kind):
        """Tells the app what the system calls its network now."""
        self.named.write_text(kind)

    def open(self, plan, environment):
        if self.told:
            plan = {**plan, "network": str(self.named)}
        file = self.named.with_name("moves.json")
        file.write_text(json.dumps(plan))
        return subprocess.Popen(
            [*self.inside(self.DEVICE), "xvfb-run", "-a", self.program],
            env={**environment, "NULL9_NETWORKS": str(file)},
            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace",
            start_new_session=True,
        )

    def stop(self):
        for name in (self.HOST, self.DEVICE, *(f"null9-{kind}" for kind in self.NETWORKS)):
            run("ip", "netns", "del", name, check=False)


class Phone:
    """An Android phone or emulator with the program installed. Android itself turns the
    networks on and off and names them."""

    PACKAGE = "io.github.sinoffate.null9"
    PORT = 9100

    def __init__(self, server):
        self.SERVER = server

    def inside(self, name):
        return ()

    HOST = None

    def adb(self, *command, **options):
        return run("adb", "shell", *command, **options)

    def start(self):
        # Only to lose packets. An emulator allows it, and a phone that refuses still works.
        run("adb", "root", check=False)
        run("adb", "wait-for-device")
        self.turn("wifi", True)
        self.turn("mobile", True)
        run("adb", "reverse", f"tcp:{self.PORT}", f"tcp:{self.PORT}")
        for right in ("RECORD_AUDIO", "POST_NOTIFICATIONS"):
            self.adb("pm", "grant", self.PACKAGE, f"android.permission.{right}", check=False)

    def turn(self, kind, on):
        """Turned on, a network counts from when Android has connected to it."""
        service, name = {"wifi": ("wifi", "WIFI"), "mobile": ("data", "MOBILE")}[kind]
        self.adb("svc", service, "enable" if on else "disable")
        for _ in range(300 if on else 0):
            if re.search(rf"NetworkAgentInfo.*{name}\W.*CONNECTED", self.adb(
                    "dumpsys", "connectivity", "networks", check=False)):
                return
            time.sleep(0.1)
        if on:
            raise RuntimeError(f"Android does not connect to {name}")

    def lose_all(self, kind, lost):
        link = {"wifi": "wlan0", "mobile": "rmnet_data0"}[kind]
        for chain, way in (("INPUT", "-i"), ("OUTPUT", "-o")):
            self.adb("iptables", "-I" if lost else "-D", chain, way, link, "-j", "DROP")

    def name(self, kind):
        pass

    def open(self, plan, environment):
        class Answer(http.server.BaseHTTPRequestHandler):
            def do_GET(self):
                body = json.dumps({**plan, "now": round(time.time() * 1000)}).encode()
                self.send_response(200)
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)

            def log_message(self, *_):
                pass

        self.answers = http.server.HTTPServer(("127.0.0.1", self.PORT), Answer)
        threading.Thread(target=self.answers.serve_forever, daemon=True).start()
        self.adb("am", "force-stop", self.PACKAGE)
        run("adb", "logcat", "-c", check=False)
        self.adb("monkey", "-p", self.PACKAGE, "-c", "android.intent.category.LAUNCHER", "1")
        return subprocess.Popen(
            ["adb", "logcat", "-v", "raw", "-s", "flutter"],
            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace",
            start_new_session=True,
        )

    def stop(self):
        with contextlib.suppress(Exception):
            self.answers.shutdown()
        self.adb("am", "force-stop", self.PACKAGE, check=False)
        self.turn("wifi", True)
        self.turn("mobile", True)


def environment_for(folder, sink):
    """Each program has a speaker and a microphone of its own."""
    return {
        **os.environ, "PULSE_SINK": sink, "PULSE_SOURCE": f"{sink}-voice.monitor",
        "LIBGL_ALWAYS_SOFTWARE": "1",
        "XDG_CONFIG_HOME": str(folder / sink), "XDG_DATA_HOME": str(folder / sink),
    }
