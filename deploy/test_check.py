"""Tries check.sh on machines that are made up, each with another thing wrong.

  python3 -I deploy/test_check.py

It needs neither Docker nor a network. test.sh runs check.sh on a real server.
"""

import os
import re
import shutil
import subprocess
import sys
import tempfile
from datetime import datetime, timedelta, timezone
from pathlib import Path

DEPLOY = Path(__file__).resolve().parent
NAME, ADDRESS = "voice.example.org", "203.0.113.5"
PARTS = ("caddy", "database", "livekit", "server")
TOOLS = "sh awk base64 cat cut date dirname env grep head ls sed sort tail tr".split()
PORTS = {("tcp", 80), ("tcp", 443), ("tcp", 7881), ("udp", 7882), ("udp", 3478), ("tcp", 7880), ("tcp", 7879)}

# Each answers from files next to it, and notes what it was asked.
DOCKER = """#!/bin/sh
echo "docker $*" >> "$STATE/asked"
case "$1 $2" in
    "version "*) cat "$STATE/version"; [ ! -e "$STATE/no-docker" ] ;;
    "info "*) case $3 in *Root*) echo /var/lib/docker ;; *) cat "$STATE/system" ;; esac ;;
    "compose version") cat "$STATE/compose" ;;
    "compose config") [ ! -e "$STATE/bad-settings" ] && printf '%s\\n' caddy database livekit server ;;
    "ps "*) cat "$STATE/containers" ;;
    inspect*) for id in "$@"; do :; done; cat "$STATE/inspect-$id" ;;
    *) exit 1 ;;
esac
"""
CURL = """#!/bin/sh
echo "curl $*" >> "$STATE/asked"
how=name
for argument in "$@"; do
    case $argument in */live-check) how=live ;; --resolve) how=here ;; http://127.0.0.1*) how=here ;; esac
done
for argument in "$@"; do case $argument in */api/*) how=api ;; esac; done
cat "$STATE/curl-$how"
exit "$(cat "$STATE/curl-$how-code" 2> /dev/null || echo 0)"
"""
SMALL = {
    "getent": 'cat "$STATE/$1"',
    "ip": 'cat "$STATE/ip"',
    "df": 'cat "$STATE/df"',
    "uname": 'cat "$STATE/uname"',
}


class Machine:
    """One where all is well, until a test changes something."""

    def __init__(self, work):
        self.work = work
        self.state, self.tools, self.proc = work / "state", work / "bin", work / "proc"
        self.folder = work / "deploy"
        for folder in (self.state, self.tools, self.proc / "net", self.folder):
            folder.mkdir(parents=True)
        for tool in TOOLS:
            (self.tools / tool).symlink_to(shutil.which(tool))
        for name, text in {"docker": DOCKER, "curl": CURL, **{k: f"#!/bin/sh\n{v}\n" for k, v in SMALL.items()}}.items():
            self.program(name, text)
        shutil.copy(DEPLOY / "check.sh", self.folder)
        shutil.copy(DEPLOY / "spare-parts.sh", self.folder)
        (self.folder / ".env").write_text(f"NULL9_DOMAIN={NAME}\nNULL9_PUBLIC_IP={ADDRESS}\nNULL9_USER=1:1\n")
        self.put(version="28.1.0\n", compose="2.40.3+ds1\n", system="Ubuntu 24.04\n", uname="x86_64\n",
                 ahostsv4=f"{ADDRESS} STREAM {NAME}\n{ADDRESS} DGRAM\n", ahostsv6=f"::ffff:{ADDRESS} STREAM {NAME}\n",
                 ip="2: eth0    inet 192.168.1.10/24 brd 192.168.1.255 scope global eth0\n")
        self.disk(50)
        self.memory(50)
        self.parts()
        self.listen(PORTS)
        for how in ("here", "name", "api"):
            self.answer(how, "This is a Null9 server.")
        self.answer("live", "live: yes")

    def program(self, name, text):
        (self.tools / name).write_text(text)
        (self.tools / name).chmod(0o755)

    def put(self, **files):
        for name, text in files.items():
            (self.state / name).write_text(text)

    def disk(self, percent, size=100_000_000):
        free = size * percent // 100
        self.put(df=f"Filesystem 1024-blocks Used Available Capacity Mounted on\n/dev/sda {size} {size - free} {free} {100 - percent}% /\n")

    def memory(self, percent):
        (self.proc / "meminfo").write_text(f"MemTotal: 8000000 kB\nMemFree: 1 kB\nMemAvailable: {80000 * percent} kB\n")

    def parts(self, folder=None, **changed):
        """What "docker ps" says: the state, the time, and how often Docker started it again."""
        lines = []
        for number, part in enumerate(PARTS):
            state, status, again = changed.get(part, ("running", "Up 3 hours", 0))
            lines.append(f"id{number}|{state}|{status}|False|{part}|{folder or self.folder}\n")
            (self.state / f"inspect-id{number}").write_text(f"{again} {100 + number}\n")
        lines.append(f"id9|exited|Exited (1) 2 hours ago|True|server|{self.folder}\n")
        self.put(containers="".join(lines))

    def listen(self, ports, owner=None, at="00000000"):
        """As in /proc/net. The process 100 is the part caddy."""
        for protocol, state in (("tcp", "0A"), ("udp", "07")):
            lines = ["  sl  local_address rem_address   st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode\n"]
            lines += [f"   0: {at}:{port:04X} 00000000:0000 {state} 00000000:00000000 00:00000000 00000000     0        0 {port} 1\n"
                      for kind, port in sorted(ports) if kind == protocol]
            # Someone's connection to such a port does not take it.
            lines += [f"   1: 0A01A8C0:{port:04X} 0200A8C0:C000 01 00000000:00000000 00:00000000 00000000     0        0 9 1\n" for _, port in PORTS]
            (self.proc / "net" / protocol).write_text("".join(lines))
        for pid, comm in ((100, "caddy"), (555, owner or "nginx")):
            process = self.proc / str(pid)
            shutil.rmtree(process, ignore_errors=True)
            (process / "fd").mkdir(parents=True)
            (process / "comm").write_text(comm + "\n")
        for number, (_, port) in enumerate(sorted(ports)):
            (self.proc / ("555" if owner else "100") / "fd" / str(number)).symlink_to(f"socket:[{port}]")

    def answer(self, how, text, status=200, code=0, days=60):
        until = datetime.now(timezone.utc) + timedelta(days=days, hours=1)
        self.put(**{f"curl-{how}": f"*  expire date: {until:%b %d %H:%M:%S %Y} GMT\n< HTTP/1.1 {status}\n{text}\nstatus {status}\n",
                    f"curl-{how}-code": str(code)})

    def setting(self, **settings):
        with (self.folder / ".env").open("a") as file:
            file.writelines(f"{name}={value}\n" for name, value in settings.items())

    def behind_a_proxy(self):
        self.setting(NULL9_SITE="http://:8480")
        self.listen((PORTS | {("tcp", 8480)}) - {("tcp", 80), ("tcp", 443)})

    def check(self, *arguments):
        env = {"PATH": str(self.tools), "STATE": str(self.state), "NULL9_CHECK_PROC": str(self.proc)}
        return subprocess.run(["sh", str(self.folder / "check.sh"), *arguments], env=env, capture_output=True, text=True, timeout=60)


def nothing_wrong(machine):
    pass


def no_docker(machine):
    (machine.tools / "docker").unlink()
    machine.listen(set())


def docker_is_off(machine):
    machine.put(version="Cannot connect to the Docker daemon\n", **{"no-docker": ""})


def docker_says_no(machine):
    machine.put(version="permission denied while trying to connect\n", **{"no-docker": ""})


def not_set_up(machine):
    (machine.folder / ".env").unlink()
    machine.put(containers="")
    machine.listen(set())


def not_set_up_next_to_a_proxy(machine):
    not_set_up(machine)
    machine.listen({("tcp", 80), ("tcp", 443)}, owner="nginx")


def not_started(machine):
    machine.put(containers="")
    machine.listen(set())


def port_taken(machine):
    machine.put(containers="")
    # A program must not be able to write to the terminal by its name.
    machine.listen({("udp", 7882)}, owner="evil\x1b[2J")


def port_taken_elsewhere(machine):
    """7880 is needed on 127.0.0.1 only."""
    machine.put(containers="")
    machine.listen({("tcp", 7880)}, owner="other", at="0A01A8C0")


def starts_again_and_again(machine):
    machine.parts(livekit=("restarting", "Restarting (1) 5 seconds ago", 9))
    machine.listen(PORTS - {("tcp", 7881), ("udp", 7882), ("udp", 3478), ("tcp", 7880)})


def up_for_a_moment(machine):
    """It holds its own ports while it is up, which is not someone else's fault."""
    machine.parts(caddy=("running", "Up 2 seconds", 4))


def shared_address(machine):
    machine.setting(NULL9_PUBLIC_IP="100.64.1.2")
    machine.put(ahostsv4="100.64.1.2 STREAM\n")


def over_tailscale(machine, here="100.99.0.5"):
    machine.behind_a_proxy()
    machine.setting(NULL9_DOMAIN="machine.example.ts.net", NULL9_PUBLIC_IP="100.99.0.5")
    machine.put(ahostsv4="100.99.0.5 STREAM\n", ip=f"5: tailscale0    inet {here}/32 scope global tailscale0\n")


def spare(machine):
    machine.setting(NULL9_MACHINE_NUMBER="2", NULL9_MACHINE_NAME="two.example.org")
    machine.answer("api", "", status=502)


def no_loopback(machine):
    machine.answer("name", "* Connection timed out", status=0, code=28)


def proxied(**answers):
    def change(machine):
        machine.behind_a_proxy()
        for how, answer in answers.items():
            machine.answer(how, **answer)
    return change


def answers(how, *arguments, **options):
    return lambda machine: machine.answer(how, *arguments, **options)


def puts(**files):
    return lambda machine: machine.put(**files)


# What is changed, and the lines that are not "fine" then. Each is a level and a part of the text.
CASES = {
    "nothing is wrong": (nothing_wrong, []),
    "Docker is not there": (no_docker, ["broken Docker is not installed"]),
    "Docker is off": (docker_is_off, ["broken Docker is installed but does not run"]),
    "someone without the right to use Docker": (docker_says_no, ["broken You may not use Docker"]),
    "Docker is too old": (puts(version="24.0.9\n"), ["broken Docker 24.0.9 is too old"]),
    "Compose is too old": (puts(compose="v2.23.3\n"), ["broken Docker Compose v2.23.3 is too old"]),
    "Docker Desktop": (puts(system="Docker Desktop\n"), ["broken This is Docker Desktop"]),
    "another processor": (puts(uname="armv7l\n"), ["broken Null9 does not run on this kind of processor"]),
    "a disk that is nearly full": (lambda m: m.disk(12), ["worth a look The disk with Null9's folder has 12 GB"]),
    "a full disk": (lambda m: m.disk(3), ["broken The disk"]),
    "little memory": (lambda m: m.memory(6), ["worth a look 480 MB of memory"]),
    "not set up": (not_set_up, ["worth a look Null9 is not set up"]),
    "not set up, and a web proxy is there": (not_set_up_next_to_a_proxy, [
        "worth a look Null9 is not set up", "worth a look Port 80 (TCP) is in use by the program \"nginx\"", "worth a look Port 443"]),
    "not started": (not_started, ["worth a look Null9 is set up but was not started"]),
    "a port is taken": (port_taken, ["worth a look Null9 is set up but was not started", 'broken Port 7882 (UDP) is in use by the program "evil2J"']),
    "a port at another address": (port_taken_elsewhere, ["worth a look Null9 is set up but was not started"]),
    "a part starts again and again": (starts_again_and_again, ['broken "livekit" does not run, so people can chat but not join calls']),
    "a part is up for a moment": (up_for_a_moment, ['broken "caddy" does not run']),
    "a part stopped": (lambda m: m.parts(server=("exited", "Exited (1)", 0)), ['broken "server" does not run']),
    "just started": (lambda m: m.parts(server=("running", "Up 9 seconds (health: starting)", 0)), ["worth a look All parts of Null9 run, but some started"]),
    "a part that listens on nothing": (lambda m: m.listen(PORTS - {("udp", 3478)}), ['broken "livekit" runs, but does not listen on port 3478']),
    "settings with a mistake": (puts(**{"bad-settings": ""}), ["broken Docker Compose can't read"]),
    "another folder": (lambda m: m.parts(folder=m.tools), ["broken This is not your server's folder"]),
    "a name without an address": (puts(ahostsv4=""), [f"broken The name {NAME} leads to no IPv4 address"]),
    "a name that leads elsewhere": (puts(ahostsv4="198.51.100.7 STREAM\n"), [f"broken The name {NAME} leads to 198.51.100.7, but Null9 gives apps {ADDRESS}"]),
    "a name that leads into the own network": (puts(ahostsv4="192.168.1.10 STREAM\n"), [f"worth a look The name {NAME} leads to 192.168.1.10 when this machine asks"]),
    "an IPv6 address of another machine": (puts(ahostsv6="2001:db8::7 STREAM\n"), [f"worth a look The name {NAME} also leads to an IPv6"]),
    "its own IPv6 address": (puts(ahostsv6="2001:db8::7 STREAM\n", ip="2: eth0    inet6 2001:db8::7/64 scope global\n"), []),
    "an address that a provider shares": (shared_address, ["broken Null9 gives apps 100.64.1.2, but internet providers share"]),
    "Tailscale": (over_tailscale, []),
    "Tailscale is off": (lambda m: over_tailscale(m, here="100.99.0.6"), ["broken This machine does not have its Tailscale address"]),
    "a spare": (spare, []),
    "no certificate yet": (answers("here", "", status=0, code=35), ["broken There is no certificate yet"]),
    "an old certificate": (answers("here", "", status=0, code=60, days=-3), ["broken The certificate ran out"]),
    "a certificate that nobody trusts": (answers("here", "", status=0, code=60), ["broken The certificate is for another name"]),
    "a certificate that is not renewed": (answers("here", "", days=4), ["worth a look The certificate ends in less than 5 days"]),
    "a server that does not answer": (answers("api", "", status=502), ["broken The Null9 server runs but does not answer"]),
    "a router that can't reach itself": (no_loopback, ["worth a look This machine can't reach itself by its name"]),
    "no curl": (lambda m: (m.tools / "curl").unlink(), ["worth a look The certificate was not looked at"]),
    "a web proxy": (proxied(), []),
    "a web proxy without live connections": (proxied(live={"text": "live: no"}), ["broken The web proxy in front of Null9 doesn't pass on live connections"]),
    "a web proxy that finds nobody": (proxied(name={"text": "", "status": 502}), ["broken Your web proxy gets no answer"]),
    "a web proxy that leads elsewhere": (proxied(name={"text": "Welcome"}), ["broken Something else than Null9 answers"]),
    "a web proxy from before the question was there": (proxied(live={"text": "", "status": 404}), ["worth a look Whether live connections get through"]),
}
LINE = re.compile(r"^(fine|worth a look|broken) +(.*)$")
GUIDE = "https://github.com/Sinoffate/null9/blob/main/docs/self-hosting.md#"


def fail(what, text):
    sys.exit(f"FAIL: {what}:\n{text}")


def anchors():
    headings = re.findall(r"^#+ (.*)$", (DEPLOY.parent / "docs/self-hosting.md").read_text(), re.MULTILINE)
    return {re.sub(r"[^a-z0-9 -]", "", heading.lower()).replace(" ", "-") for heading in headings}


def main():
    places = anchors()
    for what, (change, wanted) in CASES.items():
        with tempfile.TemporaryDirectory() as work:
            machine = Machine(Path(work))
            change(machine)
            before = {path: path.read_bytes() for path in machine.folder.iterdir()}
            done = machine.check()
            said = [match.groups() for match in map(LINE.match, done.stdout.splitlines()) if match]
            bad = [f"{level} {text}" for level, text in said if level != "fine"]
            if done.stderr or len(bad) != len(wanted) or not all(map(str.startswith, bad, wanted)):
                fail(what, f"{done.stdout}{done.stderr}\nexpected only: {wanted}")
            if done.returncode != any(line.startswith("broken") for line in wanted):
                fail(what, f"it ended with {done.returncode}")
            # Everything that isn't fine says what to do, and where the guide has it.
            guides = re.findall(r"^ +Guide: (.*)$", done.stdout, re.MULTILINE)
            if len(guides) != len(bad) or done.stdout.count("What to do: ") != len(bad) or not all(
                    guide.startswith(GUIDE) and guide.removeprefix(GUIDE) in places for guide in guides):
                fail(what, done.stdout)
            if before != {path: path.read_bytes() for path in machine.folder.iterdir()}:
                fail(what, "it changed something")

            posted = machine.check("--for-help").stdout
            private = [NAME, "example.org", "example.ts.net", str(work), *re.findall(r"\b\d+\.\d+\.\d+\.\d+\b", posted.replace("24.0.9", ""))]
            if any(word in posted for word in private) or len(re.findall(LINE.pattern, posted, re.MULTILINE)) != len(said):
                fail(f"{what}, to post", posted)
        print(f"ok: {what}")

    with tempfile.TemporaryDirectory() as work:
        machine = Machine(Path(work))
        for arguments in (["--help"], ["--for-help", "more"]):
            if machine.check(*arguments).returncode != 2:
                fail("words that it doesn't know", arguments)
        asked = machine.check() and (machine.state / "asked").read_text()
        hosts = set(re.findall(r"https?://([^/ :]+)", asked))
        if hosts != {NAME}:
            fail("it should ask only the server itself", asked)
    print("All good.")


if __name__ == "__main__":
    main()
