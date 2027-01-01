#!/usr/bin/env python3
"""Looks for a server with a question to everybody in the network (multicast DNS), and shows who
hears it. Needs root. It makes two networks with a router between them, a container with a network
of its own on the server's machine, and somebody else who only listens."""

import json
import socket
import struct
import subprocess
import sys
import time

GROUP, PORT = "224.0.0.251", 5353
WHAT = "_null9._tcp.local"


def packed(name):
    return b"".join(bytes([len(p)]) + p.encode() for p in name.split(".")) + b"\0"


def listener():
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEPORT, 1)
    sock.bind(("", PORT))
    sock.setsockopt(socket.IPPROTO_IP, socket.IP_ADD_MEMBERSHIP,
                    socket.inet_aton(GROUP) + socket.inet_aton("0.0.0.0"))
    return sock


def answer():
    """The server's part: an address is the sender's own, so it says only the port."""
    sock = listener()
    print("ready", flush=True)
    while True:
        data, who = sock.recvfrom(1500)
        if packed(WHAT) not in data or data[2] & 0x80:
            continue
        srv = struct.pack(">HHH", 0, 0, 443) + packed("server.local")
        sock.sendto(data[:2] + b"\x84\0" + struct.pack(">HHHH", 1, 1, 0, 0) + data[12:]
                    + b"\xc0\x0c" + struct.pack(">HHIH", 33, 1, 10, len(srv)) + srv, who)


def listen():
    """Somebody else in the network."""
    sock = listener()
    print("ready", flush=True)
    while True:
        data, who = sock.recvfrom(1500)
        print(json.dumps({"from": who[0], "bytes": len(data), "text": "".join(
            chr(b) if 32 < b < 127 else "." for b in data[12:])}), flush=True)


def ask():
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sock.setsockopt(socket.IPPROTO_IP, socket.IP_MULTICAST_TTL, 255)
    began = time.monotonic()
    sock.sendto(struct.pack(">6H", 7, 0, 1, 0, 0, 0) + packed(WHAT) + struct.pack(">HH", 12, 1),
                (GROUP, PORT))
    sock.settimeout(2)
    found = []
    try:
        while True:
            _, who = sock.recvfrom(1500)
            found.append({"at": who[0], "ms": round((time.monotonic() - began) * 1000, 1)})
    except TimeoutError:
        print(json.dumps(found), flush=True)


def run(*command):
    subprocess.run(command, check=True)


def spaces(do):
    for name in ("home", "away", "router", "server", "box", "pc", "other", "guest", "else"):
        subprocess.run(["ip", "netns", do, f"f9-{name}"], check=do == "add",
                       stderr=subprocess.DEVNULL)


def join(name, lan, address, gateway):
    place = f"f9-{name}"
    port = f"{name[:6]}{lan}"
    run("ip", "link", "add", port, "netns", f"f9-{lan}", "type", "veth", "peer", "name",
        f"e-{lan}", "netns", place)
    run("ip", "-n", f"f9-{lan}", "link", "set", port, "master", "sw", "up")
    run("ip", "-n", place, "link", "set", f"e-{lan}", "up")
    run("ip", "-n", place, "link", "set", "lo", "up")
    run("ip", "-n", place, "addr", "add", f"{address}/24", "dev", f"e-{lan}")
    if gateway:
        run("ip", "-n", place, "route", "add", "default", "via", gateway)


def start(place, what):
    process = subprocess.Popen(["ip", "netns", "exec", f"f9-{place}", sys.executable, __file__,
                                what], stdout=subprocess.PIPE, text=True)
    process.stdout.readline()
    return process


def main():
    spaces("del")
    spaces("add")
    running = []
    try:
        for lan in ("home", "away"):
            run("ip", "-n", f"f9-{lan}", "link", "add", "sw", "type", "bridge")
            run("ip", "-n", f"f9-{lan}", "link", "set", "sw", "up")
        for name, lan, address in (("server", "home", "192.168.50.10"),
                                   ("pc", "home", "192.168.50.21"),
                                   ("other", "home", "192.168.50.30"),
                                   ("guest", "away", "192.168.77.21"),
                                   ("else", "away", "192.168.77.30")):
            join(name, lan, address, address.rsplit(".", 1)[0] + ".1")
        join("router", "home", "192.168.50.1", None)
        join("router", "away", "192.168.77.1", None)
        run("ip", "netns", "exec", "f9-router", "sysctl", "-qw", "net.ipv4.ip_forward=1")
        # A container with a network of its own, as Docker makes it.
        run("ip", "link", "add", "docker", "netns", "f9-server", "type", "veth", "peer", "name",
            "eth0", "netns", "f9-box")
        for place, device, address in (("server", "docker", "172.18.0.1"),
                                       ("box", "eth0", "172.18.0.2")):
            run("ip", "-n", f"f9-{place}", "addr", "add", f"{address}/24", "dev", device)
            run("ip", "-n", f"f9-{place}", "link", "set", device, "up")
        run("ip", "-n", "f9-box", "route", "add", "default", "via", "172.18.0.1")
        run("ip", "netns", "exec", "f9-server", "sysctl", "-qw", "net.ipv4.ip_forward=1")
        time.sleep(2)

        def question(label, place, responder):
            others = {name: start(name, "listen") for name in ("other", "else")}
            serving = start(responder, "answer")
            said = subprocess.run(["ip", "netns", "exec", f"f9-{place}", sys.executable, __file__,
                                   "ask"], capture_output=True, text=True)
            serving.kill()
            heard = {}
            for name, process in others.items():
                process.kill()
                heard[name] = process.stdout.read().split("\n")[:-1]
            print(json.dumps({label: {"found": json.loads(said.stdout), "heard": heard}}),
                  flush=True)

        question("at home", "pc", "server")
        question("the server in a container's own network", "pc", "box")
        question("from another network behind the same router", "guest", "server")
        run("ip", "-n", "f9-router", "link", "set", "e-home", "down")
        question("at someone else's home", "guest", "server")
    finally:
        for process in running:
            process.kill()
        spaces("del")


if __name__ == "__main__":
    {"answer": answer, "listen": listen, "ask": ask}.get("".join(sys.argv[1:]), main)()
