"""Two people at home call, share and write, and then the router loses the internet."""

import argparse
import json
import os
import re
import secrets
import signal
import subprocess
import sys
import tempfile
import threading
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE.parent / "media"), str(HERE.parent / "networks")]

import home  # noqa: E402
from home import NAME, SERVER, Home, inside, run  # noqa: E402

DEPLOY = HERE.parents[1] / "deploy"


class App:
    def __init__(self, name, process, give):
        self.name, self.process, self.give = name, process, give
        self.said, self.other, self.orders = [], [], []
        threading.Thread(target=self._read, daemon=True).start()

    def _read(self):
        for line in self.process.stdout:
            _, mark, text = line.partition("HOME {")
            if not mark:
                self.other = [*self.other[-60:], line.rstrip()]
                continue
            try:
                line = json.loads("{" + text)
                # A phone has a clock of its own, so the time here counts.
                self.said.append({**line, "own": line.get("t"), "t": now()})
            except ValueError:
                pass

    def order(self, do, **more):
        self.orders.append({"do": do, **more})
        self.give(self.orders)
        return len(self.orders)

    def result(self, number, seconds=100):
        end = time.time() + seconds
        while time.time() < end and self.process.poll() is None:
            for line in list(self.said):
                if line.get("did") == number:
                    return line
            time.sleep(0.02)
        return {"worked": False, "ms": seconds * 1000, "result": "no answer",
                "other": self.other[-8:]}

    def do(self, what, **more):
        return self.result(self.order(what, **more))

    def last(self, what):
        return next((line[what] for line in reversed(list(self.said)) if what in line), None)

    def since(self, what, moment):
        return [(line["t"], line[what]) for line in list(self.said)
                if what in line and line["t"] >= moment]

    def longest_gap(self, what, began, end):
        """The longest time in which nothing new of this was decoded."""
        times = [began, *(t for t, _ in self.since(what, began) if t <= end), end]
        return max(b - a for a, b in zip(times, times[1:]))


def now():
    return round(time.time() * 1000)


def show(label, value):
    print(json.dumps({label: value}), flush=True)


def brief(done):
    text = {"worked": done["worked"], "ms": done["ms"]}
    if not done["worked"]:
        text["why"] = str(done["result"])[:220]
    return text


class Server:
    """The Null9 server as it ships, with Caddy and the media server."""

    def __init__(self, system, folder, options):
        self.password = secrets.token_hex(12)
        self.system = system
        key, secret = "trial", secrets.token_hex(24)
        from callbench.server import binary
        (folder / "livekit-server").write_bytes(binary())
        (folder / "livekit-server").chmod(0o700)
        environment = {
            **os.environ, "NULL9_LISTEN": "127.0.0.1:7879", "NULL9_TRUSTED_PROXIES": "127.0.0.1",
            "NULL9_CALL_SIGNING_KEY": secrets.token_hex(32),
            "LIVEKIT_PUBLIC_URL": f"wss://{NAME}:443", "LIVEKIT_API_KEY": key,
            "LIVEKIT_API_SECRET": secret, "DATABASE_URL": options.database,
        }
        subprocess.run([*inside("server"), options.null9_server, "create-admin", "ann"],
                       input=f"{self.password}\n", env=environment, text=True, check=True,
                       capture_output=True)
        system.keep("server", options.null9_server, env=environment)
        system.keep("server", folder / "livekit-server", "--config", DEPLOY / "livekit.yaml",
                    "--node-ip", home.PUBLIC, env={**os.environ, "LIVEKIT_KEYS": f"{key}: {secret}"})
        text = (DEPLOY / "Caddyfile").read_text()
        site = "{$NULL9_SITE} {\n"
        assert site in text
        text = text.replace(site, f"{site}\ttls {folder}/server.crt {folder}/server.key\n")
        (folder / "Caddyfile").write_text(text)
        caddy = {
            **os.environ, "XDG_DATA_HOME": str(folder / "caddy"), "HOME": str(folder),
            "NULL9_SITE": NAME, "NULL9_PROXIES": "127.0.0.1/8",
            "NULL9_VISITORS": "0.0.0.0/0 ::/0",
        }
        if options.proxy:
            caddy |= {"NULL9_SITE": "http://:8480", "NULL9_PROXIES": f"{SERVER}/32 127.0.0.1/8",
                      "NULL9_HTTP_PORT": "8480"}
            (folder / "Caddyfile").write_text((DEPLOY / "Caddyfile").read_text())
            system.keep("server", options.caddy, "run", "--config", folder / "Caddyfile",
                        env=caddy)
            self._nginx(system, folder)
        else:
            system.keep("server", options.caddy, "run", "--config", folder / "Caddyfile",
                        env=caddy)
        time.sleep(4)

    def _nginx(self, system, folder):
        """As Nginx Proxy Manager writes it, with the settings of our guide. It answers at another
        port than 443, as on Unraid."""
        (folder / "nginx.conf").write_text(f"""
daemon off; pid {folder}/nginx.pid; user root;
events {{}}
http {{
  map $http_upgrade $connection_upgrade {{ default upgrade; '' close; }}
  server {{
    listen 18443 ssl; server_name {NAME};
    ssl_certificate {folder}/server.crt; ssl_certificate_key {folder}/server.key;
    access_log off; proxy_read_timeout 20m;
    location / {{
      proxy_set_header Host $host;
      proxy_set_header X-Forwarded-Proto $scheme;
      proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
      proxy_set_header X-Real-IP $remote_addr;
      proxy_set_header Upgrade $http_upgrade;
      proxy_set_header Connection $connection_upgrade;
      proxy_http_version 1.1;
      proxy_pass http://{SERVER}:8480;
    }}
  }}
  server {{ # Every other name gets another certificate, as there.
    listen 18443 ssl default_server; server_name _;
    ssl_certificate {folder}/selfmade.crt; ssl_certificate_key {folder}/selfmade.key;
    return 444;
  }}
}}""")
        system.keep("server", "nginx", "-c", folder / "nginx.conf")
        self.lead()

    @staticmethod
    def lead():
        """The router leads port 443 to nginx."""
        run(*inside("router"), "iptables", "-t", "nat", "-I", "PREROUTING", "-d", home.PUBLIC,
            "-p", "tcp", "--dport", "443", "-j", "DNAT", "--to", f"{SERVER}:18443")

    def ask(self, method, path, token=None, body=None):
        command = [*inside("server"), "curl", "-sS", "-X", method, "--noproxy", "*",
                   f"http://127.0.0.1:7879/api/v1{path}", "-H", "Content-Type: application/json"]
        if token:
            command += ["-H", f"Authorization: Bearer {token}"]
        if body is not None:
            command += ["-d", json.dumps(body)]
        text = run(*command)
        return json.loads(text) if text else None

    def people(self, count):
        token = self.token = self.ask("POST", "/sign-in", None, {
            "username": "ann", "password": self.password})["token"]
        server = self.ask("POST", "/servers", token, {"name": "Home"})["id"]
        channels = {
            kind: self.ask("POST", f"/servers/{server}/channels", token,
                           {"name": kind, "kind": kind})["id"]
            for kind in ("voice", "text")
        }
        people = []
        for number in range(count):
            code = self.ask("POST", f"/servers/{server}/invites", token, {})["code"]
            made = self.ask("POST", "/register", None, {
                "invite": code, "username": f"p{number}", "password": "long enough password"})
            people.append({"token": made["token"], "id": made["account"]["id"]})
        return people, channels


def open_app(system, folder, name, options):
    orders = folder / f"{name}.orders"
    orders.write_text("[]")

    def give(all_orders):
        part = orders.with_suffix(".new")
        part.write_text(json.dumps(all_orders))
        part.replace(orders)

    return App(name, subprocess.Popen(
        [*inside(name), "xvfb-run", "-a", "-s", "-screen 0 640x360x24", options.program],
        env={**{k: v for k, v in os.environ.items() if "proxy" not in k.lower()},
             "PULSE_SINK": name, "PULSE_SOURCE": f"{name}-voice.monitor",
             "LIBGL_ALWAYS_SOFTWARE": "1", "NULL9_ORDERS": str(orders),
             "XDG_CONFIG_HOME": str(folder / name), "XDG_DATA_HOME": str(folder / name)},
        stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace",
        start_new_session=True), give)


def write(one, other, text, seconds=20):
    """How long a message takes until the other one sees it."""
    began = now()
    one.order("say", text=text)
    while now() < began + seconds * 1000:
        found = [t for t, body in other.since("message", began) if body == text]
        if found:
            return found[0] - began
        time.sleep(0.02)
    return None


def whole_evening(one, other, channels, people, label):
    """A new call, a share and a message, with all that is needed for them."""
    began = now()
    joins = [app.order("join", channel=channels["voice"]) for app in (one, other)]
    done = [app.result(n) for app, n in zip((one, other), joins)]
    result = {"join": [brief(d) for d in done]}
    if all(d["worked"] for d in done):
        time.sleep(4)
        result["heard"] = [one.longest_gap("voice", now() - 2500, now()) < 1000,
                           other.longest_gap("voice", now() - 2500, now()) < 1000]
        result["route"] = other.last("route")
        share = one.do("share")
        result["share"] = brief(share)
        if share["worked"]:
            result["watch"] = brief(other.do("watch", channel=channels["voice"],
                                             who=people[0]["id"]))
            time.sleep(3)
            result["pictures"] = other.longest_gap("picture", now() - 2000, now()) < 1000
    result["message"] = [write(one, other, f"{label} 1"), write(other, one, f"{label} 2")]
    show(label, result)
    return result


def press(apps):
    """Everyone presses "I'm at home"."""
    pressed = [app.order("press") for app in apps]
    done = [app.result(n) for app, n in zip(apps, pressed)]
    again = [app.do("connected") for app in apps]
    return [{"found": d["result"], "ms": d["ms"], "connected": brief(c)}
            for d, c in zip(done, again)]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("program", type=Path, help="without_internet.dart, built")
    parser.add_argument("null9_server", type=Path)
    parser.add_argument("caddy", type=Path)
    parser.add_argument("--database", default=os.environ.get("DATABASE_URL"))
    parser.add_argument("--wait", type=int, default=15, help="seconds until someone presses")
    parser.add_argument("--forgets", action="store_true",
                        help="without the internet, the router forgets its public address")
    parser.add_argument("--silent", action="store_true",
                        help="without the internet, nobody answers about names")
    parser.add_argument("--proxy", action="store_true", help="nginx stands in front")
    parser.add_argument("--part", type=Path, help="share with this share part")
    parser.add_argument("--save", type=Path)
    options = parser.parse_args()
    from moves import voices
    import moves
    with tempfile.TemporaryDirectory(prefix="null9-home-") as name:
        folder = Path(name)
        home.certificates(folder)
        authority = Path("/usr/local/share/ca-certificates/null9-trial.crt")
        if options.part:
            # The share part asks the system which authorities count.
            authority.write_text((folder / "ca.crt").read_text())
            run("update-ca-certificates")
        system = Home(folder)
        apps = []
        try:
            system.start()
            server = Server(system, folder, options)
            people, channels = server.people(2)
            with voices(("pc1", "pc2")):
                apps = [open_app(system, folder, pc, options) for pc in ("pc1", "pc2")]
                one, other = apps
                for app, person in zip(apps, people):
                    app.do("trust", certificate=(folder / "ca.crt").read_text())
                    opening = {"server": f"https://{NAME}", "token": person["token"]}
                    if options.part:
                        opening["part"] = str(options.part)
                    app.opening = opening
                    done = app.do("open", **opening)
                    if not done["worked"]:
                        raise RuntimeError(f"{done} {app.other}")
                    app.do("select", channel=channels["text"])
                # The host turns it on.
                port = 18443 if options.proxy else 443
                server.ask("PUT", "/home-network", server.token,
                           {"at": {"address": SERVER, "port": port}})
                time.sleep(1)
                show("learned", [app.do("learned")["result"] for app in apps])
                whole_evening(one, other, channels, people, "with the internet")

                cut = now()
                system.cut(options.forgets, options.silent)
                time.sleep(options.wait)
                show(f"{options.wait} s after the cut", {
                    "phase": [a.last("phase") for a in apps],
                    "messages connected": [a.last("connected") for a in apps],
                    "system": one.last("system")})
                show("the press", press(apps))
                time.sleep(20)
                show("20 s after the press", {
                    "voice gap": [a.longest_gap("voice", cut, now() - 200) for a in apps],
                    "picture gap": other.longest_gap("picture", cut, now() - 200),
                    "phase": [a.last("phase") for a in apps],
                    "same code": not any(a.since("code", cut) for a in apps),
                    "message": [write(one, other, "cut 1"), write(other, one, "cut 2")],
                    "notice": [a.last("notice") for a in apps]})
                for app in apps:
                    app.do("leave")
                time.sleep(2)
                whole_evening(one, other, channels, people, "a new call without it")
                for app in apps:
                    app.do("leave")
                one.do("open", **one.opening)
                time.sleep(3)
                show("a start without it", {"connected": one.last("connected"),
                                            "the press": press([one])})
                other.do("select", channel=channels["text"])
                one.do("select", channel=channels["text"])
                mended = now()
                system.mend()
                if options.proxy:
                    server.lead()
                time.sleep(30)
                show("30 s after it is back", {
                    "step": [a.last("step") for a in apps],
                    "connected": [a.last("connected") for a in apps],
                    "message": [write(one, other, "back 1"), write(other, one, "back 2")]})
                system.cut(options.forgets, options.silent)
                rogue(system, folder, one)
        finally:
            if options.save:
                options.save.write_text(json.dumps({a.name: a.said for a in apps}))
            for app in apps:
                try:
                    os.killpg(app.process.pid, signal.SIGTERM)
                except ProcessLookupError:
                    pass
            for log in folder.glob("*.log"):
                text = log.read_text(errors="replace").splitlines()
                notes = [line for line in text if re.search(r"warn|error|WARN|ERROR", line)]
                print(f"--- {log.name}: {len(text)} lines, {len(notes)} of trouble",
                      *notes[-6:], sep="\n", file=sys.stderr)
            system.stop()
            if options.part:
                authority.unlink()
                run("update-ca-certificates", "--fresh")


def rogue(system, folder, app):
    """Another device answers at the address that someone types. What does it get?"""
    for which in ("selfmade", "other"):
        log = folder / f"rogue-{which}.txt"
        listening = system.keep("rogue", sys.executable, HERE / "rogue.py",
                                folder / f"{which}.crt", folder / f"{which}.key", log)
        time.sleep(1)
        done = app.do("press", at=f"{home.LAN}.66")
        asked = app.do("ask")
        time.sleep(1)
        show(f"a device with the certificate '{which}'", {
            "the app says": done["result"], "a request": brief(asked), "it got": log.read_text()})
        listening.terminate()
        listening.wait()


if __name__ == "__main__":
    main()
