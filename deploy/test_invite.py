"""Opens the invite page in a real browser and checks that the invite never leaves it.

A proxy in front of the server, like the one a host may have, writes down all that the
browser sends. Needs Docker, and Chrome or Chromium. After a change in the style or the
script of invite.html, this prints the hashes that belong in the Caddyfile.
"""

import base64
import hashlib
import http.client
import http.server
import os
import re
import shutil
import socket
import subprocess
import sys
import tempfile
import threading
import time
from pathlib import Path

DEPLOY = Path(__file__).resolve().parent
CODE = "Zk3-invite_code-9xQ7wA"
ANDROID = "Mozilla/5.0 (Linux; Android 15; Pixel 9) AppleWebKit/537.36 Chrome/140.0.0.0 Mobile Safari/537.36"
NOT_INVITES = [
    "", "#", "#short", "#" + "a" * 65, f"#{CODE}%20", f"#{CODE}#{CODE}", f"#{CODE}/../x", f"#{CODE}\u00e9aaaaaaaaaaaaaaaaaaaa",
    "#<img/src=x/onerror=document.title='ran'>", "#javascript:document.title='ran'", f"#{CODE}\"onclick=\"alert(1)",
]


def check(what, passed, detail=""):
    if not passed:
        sys.exit(f"FAIL: {what}{': ' if detail else ''}{detail}")
    print(f"ok: {what}")


def free_port():
    with socket.socket() as probe:
        probe.bind(("127.0.0.1", 0))
        return probe.getsockname()[1]


def find_browser():
    names = [os.environ.get("CHROME", ""), "google-chrome", "chromium", "chromium-browser"]
    found = next((path for path in map(shutil.which, filter(None, names)) if path), None)
    return found or sys.exit("Error: this test needs Chrome or Chromium. CHROME can name it.")


def start_proxy(port, sent):
    class Proxy(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            sent.append(f"{self.requestline}\n{self.headers}")
            server = http.client.HTTPConnection("127.0.0.1", port, timeout=10)
            server.request("GET", self.path, headers=dict(self.headers.items()))
            answer = server.getresponse()
            body = answer.read()
            self.send_response(answer.status)
            for name, value in answer.getheaders():
                if name.lower() not in ("transfer-encoding", "connection", "content-length"):
                    self.send_header(name, value)
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def log_message(self, *_):
            pass

    proxy = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Proxy)
    threading.Thread(target=proxy.serve_forever, daemon=True).start()
    return proxy.server_port


def open_page(browser, url, agent=None):
    """Return the page as it stands once its script has run."""
    with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as profile:
        command = [browser, "--headless=new", "--disable-gpu", "--no-first-run", "--disable-background-networking",
                   f"--user-data-dir={profile}", "--no-proxy-server", "--dump-dom"]
        if os.geteuid() == 0:
            command.append("--no-sandbox")
        if agent:
            command.append(f"--user-agent={agent}")
        return subprocess.run([*command, url], capture_output=True, text=True, timeout=60, check=True).stdout


def is_hidden(page, name):
    return "hidden" in re.search(rf'<\w+[^>]*\bid="{name}"[^>]*>', page)[0]


def main():
    browser = find_browser()
    html = (DEPLOY / "invite.html").read_text(encoding="utf-8")
    caddyfile = (DEPLOY / "Caddyfile").read_text(encoding="utf-8")
    for tag in ("style", "script"):
        [content] = re.findall(rf"<{tag}>(.*?)</{tag}>", html, re.DOTALL)
        wanted = f"'sha256-{base64.b64encode(hashlib.sha256(content.encode()).digest()).decode()}'"
        check(f"the Caddyfile allows the page's {tag}", f"{tag}-src {wanted};" in caddyfile, f"it should say {wanted}")

    image = re.search(r"image: (caddy:\S+)", (DEPLOY / "compose.yaml").read_text(encoding="utf-8"))[1]
    port, sent = free_port(), []
    container = subprocess.run(
        ["docker", "run", "-d", "--rm", "--network", "host", "--read-only", "--tmpfs", "/data", "--tmpfs", "/config",
         # As setup.sh sets them with --proxy-port.
         "-e", f"NULL9_SITE=http://:{port}", "-e", "NULL9_PROXIES=private_ranges", "-e", "NULL9_VISITORS=private_ranges",
         "-e", f"NULL9_HTTP_PORT={port}",
         "-v", f"{DEPLOY}/Caddyfile:/etc/caddy/Caddyfile:ro", "-v", f"{DEPLOY}/invite.html:/srv/invite.html:ro", image],
        check=True, capture_output=True, text=True).stdout.strip()
    try:
        for _ in range(100):
            try:
                server = http.client.HTTPConnection("127.0.0.1", port, timeout=5)
                server.request("GET", "/invite")
                answer = server.getresponse()
                break
            except OSError:
                time.sleep(0.1)
        else:
            sys.exit("FAIL: the web server did not start")
        policy = answer.getheader("Content-Security-Policy") or ""
        rules = dict(rule.strip().split(" ", 1) for rule in policy.split(";") if rule.strip())
        loose = {name: value for name, value in rules.items()
                 if value != "'none'" and not re.fullmatch(r"'sha256-[A-Za-z0-9+/=]+'", value)}
        check("the page may load nothing", answer.status == 200 and rules.get("default-src") == "'none'"
              and loose == {"img-src": "data:"}, f"{answer.status} {policy}")
        check("no other page can show it, or learn its address", rules.get("frame-ancestors") == "'none'"
              and answer.getheader("Referrer-Policy") == "no-referrer")

        here = f"127.0.0.1:{start_proxy(port, sent)}"
        page = open_page(browser, f"http://{here}/invite#{CODE}")
        check("an invite opens the app, behind another web proxy", not is_hidden(page, "invited")
              and is_hidden(page, "broken") and f'href="null9://{here}/invite#{CODE}"' in page, page)
        check("it can be copied by hand", f'<code id="invite">{here}#{CODE}</code>' in page)
        check("it says nothing about guests", is_hidden(page, "pass"))
        check("a computer is told what to download", not is_hidden(page, "computer") and is_hidden(page, "android"))
        page = open_page(browser, f"http://{here}/invite#{CODE}", ANDROID)
        check("a phone is told how to install", not is_hidden(page, "android") and is_hidden(page, "computer"))
        page = open_page(browser, f"http://{here}/guest#{CODE}")
        check("a guest pass opens the app as one", not is_hidden(page, "invited") and not is_hidden(page, "pass")
              and f'href="null9://{here}/guest#{CODE}"' in page, page)
        check("it can be copied by hand too", f'<code id="invite">http://{here}/guest#{CODE}</code>' in page)
        for ending in NOT_INVITES:
            page = open_page(browser, f"http://{here}/invite{ending}")
            check(f"{ending[:30] or 'nothing'!r} is no invite", is_hidden(page, "invited")
                  and not is_hidden(page, "broken") and "null9://" not in re.sub(r"<script>.*?</script>", "", page, flags=re.DOTALL)
                  and "<title>Join on Null9</title>" in page and "onerror" not in page, page)

        paths = {request.split()[1] for request in sent}
        check("the browser asked for the pages and nothing else", paths == {"/invite", "/guest"}, str(paths))
        logs = subprocess.run(["docker", "logs", container], capture_output=True, text=True, check=True)
        check("the invite was not sent, so no proxy or server can log it",
              CODE not in "".join(sent) + logs.stdout + logs.stderr)
    finally:
        subprocess.run(["docker", "rm", "-f", container], capture_output=True, check=False)


if __name__ == "__main__":
    main()
    print("All good.")
