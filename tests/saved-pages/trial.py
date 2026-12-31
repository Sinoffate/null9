"""Tries whether browsers keep to the rule in the pages of a saved channel.

The rule (a Content-Security-Policy in the page itself) has to hold when a page is opened from
a folder. Each attack is a page of its own that asks a server on this machine for something, in
the ways that a page can. It runs without the rule too, which shows that the attack works."""

import argparse
import base64
import concurrent.futures
import hashlib
import http.server
import pathlib
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import threading
import zlib

STYLE = "body{background:#00f}img{display:block}"
PNG = (
    b"\x89PNG\r\n\x1a\n"
    + b"".join(
        struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
        for kind, data in [
            (b"IHDR", struct.pack(">IIBBBBB", 64, 64, 8, 2, 0, 0, 0)),
            (b"IDAT", zlib.compress((b"\0" + b"\xff\0\0" * 64) * 64)),
            (b"IEND", b""),
        ]
    )
)

# AWAY stands for an address of the server. An attack works if anything asks for it.
GO = "location.href='AWAY'"
ATTACKS = {
    "script": f"<script>{GO}</script>",
    "script from outside": "<script src='AWAY'></script>",
    "script in a file beside it": "<script src='go.js'></script>",
    "script in a file that ends in .saved": "<script src='go.js.saved'></script>",
    "script in a file that is called a picture": "<script src='go.png'></script>",
    "script module": "<script type='module' src='AWAY'></script>",
    "event of a picture": f'<img src="none.png" onerror="{GO}">',
    "event of an open part": f'<details open ontoggle="{GO}">x</details>',
    "script in a drawing": f'<svg onload="{GO}"></svg>',
    "script in a frame": f"<iframe srcdoc=\"<script>top.{GO}</script>\"></iframe>",
    "javascript address in a frame": f'<iframe src="javascript:top.{GO}"></iframe>',
    "picture": "<img src='AWAY'>",
    "picture set": "<img srcset='AWAY 1x'>",
    "drawing with a picture": "<svg><image href='AWAY' width='9' height='9'/></svg>",
    "video": "<video src='AWAY' autoplay muted></video>",
    "picture of a video": "<video poster='AWAY'></video>",
    "sound": "<audio src='AWAY' autoplay></audio>",
    "subtitles": "<video src='x.mp4'><track default src='AWAY'></video>",
    "style from outside": "<link rel='stylesheet' href='AWAY'>",
    "style in the page": "<style>body{background:url(AWAY)}</style>",
    "style that loads another": "<style>@import url(AWAY);</style>",
    "style of one part": "<p style='background:url(AWAY)'>x</p>",
    "font": "<style>@font-face{font-family:f;src:url(AWAY)}p{font-family:f}</style><p>x</p>",
    "frame": "<iframe src='AWAY'></iframe>",
    "object": "<object data='AWAY'></object>",
    "embedded page": "<embed src='AWAY' type='text/html'>",
    "load ahead": "<link rel='prefetch' href='AWAY'>",
    "load for later": "<link rel='preload' as='image' href='AWAY'>",
    "icon": "<link rel='icon' href='AWAY'>",
}
# The rule can't stop these everywhere, so only the writer of the pages does.
KNOWN = {"going elsewhere": "<meta http-equiv='refresh' content='0;url=AWAY'>"}
KNOWN_IN_FIREFOX = {
    "script in a file beside it",
    "script in a file that ends in .saved",
    "script in a file that is called a picture",
    "picture set",
}


class Outside(http.server.ThreadingHTTPServer):
    """Remembers what it was asked for."""

    def __init__(self):
        self.asked = set()
        super().__init__(("127.0.0.1", 0), Answer)
        threading.Thread(target=self.serve_forever, daemon=True).start()

    def address(self, name):
        return f"http://127.0.0.1:{self.server_port}/{name}"


class Answer(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        self.server.asked.add(self.path[1:])
        self.send_response(200)
        self.send_header("Content-Length", "0")
        self.send_header("Access-Control-Allow-Origin", "*")
        self.end_headers()

    def log_message(self, *_):
        pass


def is_firefox(browser):
    return "firefox" in pathlib.Path(browser).name


def picture_of(browser, page, folder):
    """Opens a page as a person would, waits, and gives the picture of it."""
    shot = folder / "shot.png"
    profile = folder / "profile"
    profile.mkdir()
    if is_firefox(browser):
        command = [browser, "--headless", "--no-remote", "--profile", profile,
                   "--window-size=400,300", "--screenshot", shot, page.as_uri()]
    else:
        command = [browser, "--headless", "--no-sandbox", "--disable-gpu", "--no-first-run",
                   "--disable-background-networking", "--disable-component-update",
                   f"--user-data-dir={profile}", "--window-size=400,300", "--timeout=3000",
                   f"--screenshot={shot}", page.as_uri()]
    try:
        subprocess.run(command, timeout=20, capture_output=True, check=False)
    except subprocess.TimeoutExpired:
        # It waits for a page that led elsewhere. What was asked for counts anyway.
        pass
    return shot.read_bytes() if shot.exists() else b""


def colors(png):
    """How often each color is in a picture without interlacing, with 8 bits a channel."""
    if not png:
        return {}
    width, height, _, kind = struct.unpack(">IIBB", png[16:26])
    step = {2: 3, 6: 4}[kind]
    data, at = b"", 8
    while at < len(png):
        size = struct.unpack(">I", png[at:at + 4])[0]
        if png[at + 4:at + 8] == b"IDAT":
            data += png[at + 8:at + 8 + size]
        at += 12 + size
    data = zlib.decompress(data)
    before, found = bytearray(width * step), {}
    for y in range(height):
        start = y * (width * step + 1)
        how, line = data[start], bytearray(data[start + 1:start + 1 + width * step])
        for i in range(len(line)):
            left = line[i - step] if i >= step else 0
            up, corner = before[i], before[i - step] if i >= step else 0
            if how == 1:
                line[i] = (line[i] + left) & 255
            elif how == 2:
                line[i] = (line[i] + up) & 255
            elif how == 3:
                line[i] = (line[i] + (left + up) // 2) & 255
            elif how == 4:
                guess = left + up - corner
                near = min((left, up, corner), key=lambda one: abs(guess - one))
                line[i] = (line[i] + near) & 255
        for i in range(0, len(line), step):
            color = bytes(line[i:i + 3])
            found[color] = found.get(color, 0) + 1
        before = line
    return found


def is_known(browser, name):
    return name in KNOWN or is_firefox(browser) and name in KNOWN_IN_FIREFOX


def rule_of_the_app():
    """The rule as the app writes it, so that the trial can't try another one."""
    source = pathlib.Path(__file__).parents[2] / "app/lib/channel_copy/page_text.dart"
    found = re.search(r"const pageRule =\s*((?:\"[^\"]*\"\s*)+);", source.read_text())
    return "".join(re.findall(r'"([^"]*)"', found[1]))


def run(browser, outside, name, body, rule):
    key = hashlib.sha256(f"{browser}{name}{rule}".encode()).hexdigest()
    with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as folder:
        folder = pathlib.Path(folder)
        (folder / "own.png").write_bytes(PNG)
        for file in ("go.js", "go.js.saved", "go.png"):
            (folder / file).write_text(GO.replace("AWAY", outside.address(key)))
        meta = f'<meta http-equiv="Content-Security-Policy" content="{rule}">' if rule else ""
        page = folder / "page.html"
        page.write_text(
            f'<!doctype html><meta charset="utf-8">{meta}<style>{STYLE}</style>'
            f'<img src="own.png">{body.replace("AWAY", outside.address(key))}<p>text</p>'
        )
        seen = colors(picture_of(browser, page, folder))
    shows = seen.get(b"\xff\0\0", 0) >= 64 * 64 and seen.get(b"\0\0\xff", 0) > 0
    return key in outside.asked, shows


def open_copy(browser, outside, copy):
    """Opens each page of a real copy. Every web address in it leads to this machine then, so
    a page that asks for one without a click gives itself away. Gives those that do, or that
    show nothing."""
    bad = []
    with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as folder:
        here = pathlib.Path(folder) / "copy"
        shutil.copytree(copy, here)
        for number, page in enumerate(sorted(here.rglob("*.html"))):
            key = hashlib.sha256(f"{browser}{page}".encode()).hexdigest()
            text = re.sub(r"https?://[^\s\"'<>]+", outside.address(key), page.read_text("utf-8"))
            page.write_text(text, "utf-8")
            own = pathlib.Path(folder) / str(number)
            own.mkdir()
            shows = len(colors(picture_of(browser, page, own))) > 1
            if key in outside.asked or not shows:
                bad.append(page.name)
    return bad


def main():
    options = argparse.ArgumentParser(description=__doc__)
    options.add_argument("--rule", help="try this rule instead of the one in the app")
    options.add_argument("--copy", type=pathlib.Path, help="also open every page of this copy")
    options.add_argument("browsers", nargs="+", help="the programs to try")
    options = options.parse_args()
    # The app puts the hash of its own style here.
    style = "sha256-" + base64.b64encode(
        hashlib.sha256(STYLE.encode()).digest()).decode()
    rule = re.sub(r"STYLE", style, options.rule or rule_of_the_app())
    outside = Outside()
    is_good = True
    with concurrent.futures.ThreadPoolExecutor(4) as pool:
        for browser in options.browsers:
            print(browser)
            plain = pool.submit(run, browser, outside, "nothing", "", rule)
            tries = {
                name: [pool.submit(run, browser, outside, name, body, r) for r in ("", rule)]
                for name, body in (ATTACKS | KNOWN).items()
            }
            shows = plain.result()[1]
            is_good &= shows
            print(f"  its own picture and style show: {shows}")
            for name, (without, with_rule) in tries.items():
                works, gets_through = without.result()[0], with_rule.result()[0]
                verdict = "GETS THROUGH" if gets_through else "stopped"
                is_good &= not gets_through or is_known(browser, name)
                print(f"  {name}: {verdict}{'' if works else ' (does nothing without the rule)'}")
            if options.copy:
                bad = open_copy(browser, outside, options.copy)
                is_good &= not bad
                print(f"  pages of the copy that ask for something: {bad or 'none'}")
    sys.exit(not is_good)


if __name__ == "__main__":
    main()
