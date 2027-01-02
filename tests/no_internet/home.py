"""A home network whose router can lose the internet, out of network namespaces. Needs root."""

import contextlib
import json
import os
import subprocess
import time
from pathlib import Path

NAME = "null9.home.test"
PUBLIC = "203.0.113.7"  # The home's address on the internet.
DNS = "198.51.100.1"  # Out there.
LAN = "192.168.50"
SERVER = f"{LAN}.10"
PLACES = {"server": 10, "pc1": 20, "pc2": 21, "rogue": 66}


def run(*command, check=True, **options):
    done = subprocess.run([str(c) for c in command], capture_output=True, text=True, **options)
    if check and done.returncode:
        raise RuntimeError(f"{' '.join(map(str, command))}: {done.stderr.strip()} {done.stdout}")
    return done.stdout


def inside(name):
    return ("ip", "netns", "exec", f"n9-{name}")


class Home:
    def __init__(self, folder):
        self.folder = folder
        self.running = []

    def start(self):
        self.stop()
        for name in ("internet", "router", *PLACES):
            run("ip", "netns", "add", f"n9-{name}")
            run("ip", "-n", f"n9-{name}", "link", "set", "lo", "up")
        router = ("ip", "-n", "n9-router")
        run(*router, "link", "add", "lan", "type", "bridge")
        run(*router, "addr", "add", f"{LAN}.1/24", "dev", "lan")
        run(*router, "link", "set", "lan", "up")
        for name, number in PLACES.items():
            run("ip", "link", "add", "eth0", "netns", f"n9-{name}", "type", "veth",
                "peer", "name", name, "netns", "n9-router")
            run(*router, "link", "set", name, "master", "lan", "up")
            self.place(name, number)
        run("ip", "link", "add", "wan", "netns", "n9-router", "type", "veth",
            "peer", "name", "home", "netns", "n9-internet")
        run(*router, "addr", "add", f"{PUBLIC}/24", "dev", "wan")
        run(*router, "link", "set", "wan", "up")
        run("ip", "-n", "n9-internet", "addr", "add", "203.0.113.1/24", "dev", "home")
        run("ip", "-n", "n9-internet", "addr", "add", f"{DNS}/32", "dev", "lo")
        run("ip", "-n", "n9-internet", "link", "set", "home", "up")
        run(*router, "route", "add", "default", "via", "203.0.113.1")
        run(*inside("router"), "sysctl", "-qw", "net.ipv4.ip_forward=1")
        # Ports that are not forwarded get no answer, as from most routers.
        self.rules(True)
        names = Path("/etc/netns")
        for name in PLACES:
            (names / f"n9-{name}").mkdir(parents=True, exist_ok=True)
            (names / f"n9-{name}/resolv.conf").write_text(f"nameserver {LAN}.1\n")
            (names / f"n9-{name}/nsswitch.conf").write_text("hosts: files dns\n")
        self.keep("internet", "dnsmasq", "-k", "-C", "/dev/null", "--no-resolv", "--no-hosts",
                  f"--address=/{NAME}/{PUBLIC}", f"--listen-address={DNS}", "--bind-interfaces",
                  "--local-ttl=60", "--pid-file=")
        # It keeps names for a minute, as the owner of the name asked for.
        self.router_names()

    def router_names(self):
        self.names = self.keep(
            "router", "dnsmasq", "-k", "-C", "/dev/null", "--no-resolv", "--no-hosts",
            f"--server={DNS}", f"--listen-address={LAN}.1", "--bind-interfaces", "--pid-file=")

    def place(self, name, number, prefix=LAN):
        """Gives a machine its address, or another one."""
        space = ("ip", "-n", f"n9-{name}")
        run(*space, "addr", "flush", "dev", "eth0")
        run(*space, "addr", "add", f"{prefix}.{number}/24", "dev", "eth0")
        run(*space, "link", "set", "eth0", "up")
        run(*space, "route", "replace", "default", "via", f"{LAN}.1")

    def rules(self, on):
        """What a router does for its public address, also for those at home."""
        tables = inside("router")
        run(*tables, "iptables", "-t", "nat", "-F")
        if not on:
            return
        for protocol, port in (("tcp", 80), ("tcp", 443), ("tcp", 7881), ("udp", 7882),
                               ("udp", 3478)):
            run(*tables, "iptables", "-t", "nat", "-A", "PREROUTING", "-d", PUBLIC, "-p",
                protocol, "--dport", port, "-j", "DNAT", "--to", SERVER)
        run(*tables, "iptables", "-t", "nat", "-A", "POSTROUTING", "-o", "wan", "-j", "MASQUERADE")
        run(*tables, "iptables", "-t", "nat", "-A", "POSTROUTING", "-s", f"{LAN}.0/24", "-d",
            SERVER, "-j", "MASQUERADE")

    def cut(self, forgets, silent):
        """Loses the internet. A router that forgets has no public address any more, and with it
        loses all that it did for that. A silent one gives no answer about names at all."""
        run("ip", "-n", "n9-internet", "link", "set", "home", "down")
        if forgets:
            run("ip", "-n", "n9-router", "addr", "flush", "dev", "wan")
            self.rules(False)
            run(*inside("router"), "conntrack", "-F", check=False)
        # It forgets names too, or the trial would have to wait for a minute.
        self.names.terminate()
        self.names.wait()
        self.router_names()
        if silent:
            run(*inside("router"), "iptables", "-I", "INPUT", "-p", "udp", "--dport", "53",
                "-j", "DROP")

    def mend(self):
        router = ("ip", "-n", "n9-router")
        run(*inside("router"), "iptables", "-F", "INPUT")
        run("ip", "-n", "n9-internet", "link", "set", "home", "up")
        run(*router, "addr", "replace", f"{PUBLIC}/24", "dev", "wan")
        run(*router, "route", "replace", "default", "via", "203.0.113.1")
        self.rules(True)

    def keep(self, place, *command, **options):
        """Runs something until the end."""
        log = (self.folder / f"{place}-{Path(str(command[0])).name}.log").open("a")
        process = subprocess.Popen([*inside(place), *map(str, command)],
                                   stdin=subprocess.DEVNULL, stdout=log, stderr=log, **options)
        self.running.append(process)
        return process

    def stop(self):
        for process in reversed(self.running):
            process.terminate()
            with contextlib.suppress(subprocess.TimeoutExpired):
                process.wait(5)
            process.kill()
        for name in ("internet", "router", *PLACES):
            run("ip", "netns", "del", f"n9-{name}", check=False)


def certificates(folder):
    """An authority for the trial, a certificate for the server, and two wrong ones."""
    def openssl(*command):
        run("openssl", *command, cwd=folder)

    openssl("req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "9", "-keyout", "ca.key",
            "-out", "ca.crt", "-subj", "/CN=Null9 trial")
    for name, host in (("server", NAME), ("other", "other.home.test")):
        openssl("req", "-newkey", "rsa:2048", "-nodes", "-keyout", f"{name}.key", "-out",
                f"{name}.csr", "-subj", f"/CN={host}")
        (folder / "names").write_text(f"subjectAltName=DNS:{host}\n")
        openssl("x509", "-req", "-in", f"{name}.csr", "-CA", "ca.crt", "-CAkey", "ca.key",
                "-CAcreateserial", "-days", "5", "-extfile", "names", "-out", f"{name}.crt")
    # The right name, but nobody vouches for it.
    openssl("req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "5", "-keyout",
            "selfmade.key", "-out", "selfmade.crt", "-subj", f"/CN={NAME}", "-addext",
            f"subjectAltName=DNS:{NAME}")
