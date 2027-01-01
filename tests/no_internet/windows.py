"""The trial on one Windows computer: the server stands on it, and then it loses the internet.

GitHub's Windows machines have no sound, so nobody in this call may speak. What they share goes
over the same connection."""

import argparse
import json
import os
import secrets
import subprocess
import sys
import tempfile
import time
from pathlib import Path

import home
from home import NAME
from trial import DEPLOY, App, brief, now, show, tries, write

HOSTS = Path(r"C:\Windows\System32\drivers\etc\hosts")


def shell(command):
    done = subprocess.run(["powershell", "-NoProfile", "-Command", command], capture_output=True,
                          text=True)
    return (done.stdout + done.stderr).strip()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("program", "null9_server", "livekit", "caddy"):
        parser.add_argument(name, type=Path)
    parser.add_argument("--hint", action="store_true")
    parser.add_argument("--always-there", action="store_true",
                        help="the app does not believe that there is no connection")
    parser.add_argument("--part", type=Path)
    options = parser.parse_args()
    # What the computer calls itself at home.
    address = shell("(Get-NetIPConfiguration | ? IPv4DefaultGateway | select -First 1)"
                    ".IPv4Address.IPAddress")
    gateway = shell("(Get-NetRoute -DestinationPrefix 0.0.0.0/0 | select -First 1).NextHop")
    index = shell("(Get-NetRoute -DestinationPrefix 0.0.0.0/0 | select -First 1).ifIndex")
    usual = HOSTS.read_text()
    running, apps = [], []
    with tempfile.TemporaryDirectory(prefix="n9", ignore_cleanup_errors=True) as name:
        folder = Path(name)
        home.certificates(folder)
        # The share part asks Windows itself which authorities count.
        print(shell(f"Import-Certificate -FilePath {folder}\\ca.crt "
                    "-CertStoreLocation Cert:\\LocalMachine\\Root | Out-String")[:200])
        key, secret, password = "trial", secrets.token_hex(24), secrets.token_hex(12)
        environment = {
            **os.environ, "NULL9_LISTEN": "127.0.0.1:7879", "NULL9_TRUSTED_PROXIES": "127.0.0.1",
            "NULL9_CALL_SIGNING_KEY": secrets.token_hex(32),
            "LIVEKIT_PUBLIC_URL": f"wss://{NAME}:443", "LIVEKIT_API_KEY": key,
            "LIVEKIT_API_SECRET": secret, "LIVEKIT_KEYS": f"{key}: {secret}",
            "NULL9_HTTP_PORT": "8080",  # Something of GitHub's has port 80.
            "NULL9_SITE": NAME, "NULL9_PROXIES": "127.0.0.1/8",
            "NULL9_VISITORS": "0.0.0.0/0 ::/0", "APPDATA": str(folder / "caddy"),
        }
        made = subprocess.run([options.null9_server, "create-admin", "ann"], text=True,
                              input=f"{password}\n", env=environment, capture_output=True)
        print(made.stdout, made.stderr)
        site = "{$NULL9_SITE} {\n"
        text = (DEPLOY / "Caddyfile").read_text().replace(
            site, f"{site}\ttls {folder.as_posix()}/server.crt {folder.as_posix()}/server.key\n")
        (folder / "Caddyfile").write_text(text)

        def keep(*command):
            log = (folder / f"{Path(command[0]).stem}.log").open("w")
            running.append(subprocess.Popen(list(map(str, command)), env=environment, stdout=log,
                                            stderr=log))

        def ask(method, path, token=None, body=None):
            command = ["curl.exe", "-sS", "-X", method, "--noproxy", "*",
                       f"http://127.0.0.1:7879/api/v1{path}", "-H",
                       "Content-Type: application/json"]
            if token:
                command += ["-H", f"Authorization: Bearer {token}"]
            if body is not None:
                command += ["-d", json.dumps(body)]
            text = subprocess.run(command, capture_output=True, text=True).stdout
            return json.loads(text) if text else None

        def open_app(name):
            orders = folder / f"{name}.orders"
            orders.write_text("[]")

            def give(all_orders):
                part = orders.with_suffix(".new")
                part.write_text(json.dumps(all_orders))
                for _ in range(100):
                    try:
                        return part.replace(orders)
                    except PermissionError:  # The app is reading it.
                        time.sleep(0.01)

            return App(name, subprocess.Popen(
                [options.program], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
                errors="replace", env={**os.environ, "NULL9_ORDERS": str(orders),
                                       "APPDATA": str(folder / name),
                                       "LOCALAPPDATA": str(folder / name)}), give)

        try:
            keep(options.null9_server)
            keep(options.livekit, "--config", DEPLOY / "livekit.yaml", "--node-ip", home.PUBLIC)
            keep(options.caddy, "run", "--config", folder / "Caddyfile")
            HOSTS.write_text(f"{usual}\n{address} {NAME}\n")
            time.sleep(5)
            token = ask("POST", "/sign-in", None, {"username": "ann", "password": password})["token"]
            server = ask("POST", "/servers", token, {"name": "Home"})
            roles = ask("GET", f"/servers/{server['id']}", token)["roles"]
            everyone = next(role["id"] for role in roles if role["position"] == 0)
            channels = {}
            for kind in ("voice", "text"):
                body = {"name": kind, "kind": kind}
                if kind == "voice":
                    body["overrides"] = [{"role_id": everyone, "deny": ["speak"]}]
                answer = ask("POST", f"/servers/{server['id']}/channels", token, body)
                if "id" not in answer:
                    raise RuntimeError(f"{answer} {json.dumps(server)[:600]}")
                channels[kind] = answer["id"]
            people = []
            for number in range(2):
                code = ask("POST", f"/servers/{server['id']}/invites", token, {})["code"]
                made = ask("POST", "/register", None, {
                    "invite": code, "username": f"p{number}", "password": "long enough password"})
                people.append({"token": made["token"], "id": made["account"]["id"]})
            apps = [open_app(name) for name in ("one", "other")]
            one, other = apps
            for app, person in zip(apps, people):
                app.do("trust", certificate=(folder / "ca.crt").read_text())
                if options.always_there:
                    app.do("always there")
                if options.hint:
                    app.do("home", name=NAME, address=address, port=443)
                app.opening = {"server": f"https://{NAME}", "token": person["token"]}
                if options.part and app is one:
                    app.opening["part"] = str(options.part)
                done = app.do("open", **app.opening)
                if not done["worked"]:
                    raise RuntimeError(f"{done} {app.other}")
                app.do("select", channel=channels["text"])

            def evening(label):
                began = now()
                # One is enough to see that it fails.
                who = apps if options.always_there or label.startswith("with") else apps[:1]
                joins = [brief(app.do("join", channel=channels["voice"])) for app in who]
                result = {"join": joins, "system": one.last("system")}
                if all(done["worked"] for done in joins):
                    result["share"] = brief(one.do("share"))
                    if result["share"]["worked"]:
                        result["watch"] = brief(other.do("watch", channel=channels["voice"],
                                                         who=people[0]["id"]))
                        time.sleep(3)
                        result["pictures"] = (
                            other.longest_gap("picture", now() - 2000, now()) < 1000)
                result["message"] = [write(one, other, f"{label} 1"),
                                     write(other, one, f"{label} 2")]
                result["tries"] = tries(one, began)
                show(label, result)

            evening("with the internet")
            cut = now()
            # GitHub gives up on a machine that is away for too long, whatever happens here.
            subprocess.Popen(["powershell", "-NoProfile", "-Command", "Start-Sleep 170; "
                              f"New-NetRoute -DestinationPrefix 0.0.0.0/0 -NextHop {gateway} "
                              f"-InterfaceIndex {index}"])
            HOSTS.write_text(usual)
            shell("Clear-DnsClientCache; Remove-NetRoute -DestinationPrefix 0.0.0.0/0 "
                  "-Confirm:$false")
            time.sleep(30)
            show("30 s after the cut", {
                "windows says": shell("Get-NetConnectionProfile | select -Expand IPv4Connectivity"),
                "picture gap": other.longest_gap("picture", cut, now() - 200),
                "phase": [a.last("phase") for a in apps],
                "connected": [a.last("connected") for a in apps],
                "message": [write(one, other, "cut 1"), write(other, one, "cut 2")],
                "system": [(t - cut, v) for t, v in one.since("system", cut)],
                "tries": tries(one, cut)})
            for app in apps:
                app.do("leave")
            time.sleep(2)
            evening("a new call without it")
            for app in apps:
                app.do("leave")
            show("a start without it", brief(one.do("open", **one.opening)))
        finally:
            HOSTS.write_text(usual)
            print(shell(f"New-NetRoute -DestinationPrefix 0.0.0.0/0 -NextHop {gateway} "
                        f"-InterfaceIndex {index} | Out-String")[:300])
            for app in apps:
                print(app.name, *app.other[-12:], sep="\n")
                app.process.kill()
            for process in running:
                process.kill()
            time.sleep(1)
            for log in folder.glob("*.log"):
                print(f"--- {log.name}", *log.read_text(errors="replace").splitlines()[-4:],
                      sep="\n")


if __name__ == "__main__":
    main()
