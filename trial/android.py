"""Updates the installed Android app by pressing its own buttons and Android's."""

import json
import re
import subprocess
import sys
import time
import xml.etree.ElementTree as ET
from pathlib import Path

APP = "io.github.sinoffate.null9"
TRIAL = Path(sys.argv[1])
SHOTS = Path("shots")
SHOTS.mkdir(exist_ok=True)
count = 0


def adb(*command, check=True):
    return subprocess.run(["adb", *command], check=check, capture_output=True, timeout=300).stdout


def shot(name):
    global count
    count += 1
    (SHOTS / f"{count:02}-{re.sub(r'[^a-z0-9]+', '-', name.lower())}.png").write_bytes(
        adb("exec-out", "screencap", "-p"))


def parts():
    adb("shell", "uiautomator", "dump", "/sdcard/ui.xml", check=False)
    try:
        root = ET.fromstring(adb("exec-out", "cat", "/sdcard/ui.xml", check=False))
    except ET.ParseError:
        return []
    adb("shell", "rm", "-f", "/sdcard/ui.xml")
    found = []
    for node in root.iter("node"):
        box = [int(n) for n in re.findall(r"\d+", node.get("bounds", ""))]
        for text in {node.get("text"), node.get("content-desc")} - {"", None}:
            found.append((text, box, node))
    return found


def wait(*patterns, seconds=90):
    """The first of these patterns that is on the screen, with its place."""
    until = time.time() + seconds
    while time.time() < until:
        seen = parts()
        stuck = [box for text, box, _ in seen if text == "Wait"]
        if stuck:
            left, top, right, bottom = stuck[0]
            adb("shell", "input", "tap", str((left + right) // 2), str((top + bottom) // 2))
            continue
        for pattern in patterns:
            for text, box, _ in seen:
                if re.search(pattern, text):
                    return pattern, box
        time.sleep(1)
    shot("missing")
    print(*(f"  {text!r} {box}" for text, box, _ in parts()), sep="\n")
    raise SystemExit(f"Nothing on the screen says {patterns}.")


def press(*patterns, **options):
    wait(*patterns, **options)
    time.sleep(1)
    pattern, (left, top, right, bottom) = wait(*patterns, **options)
    shot(pattern)
    adb("shell", "input", "tap", str((left + right) // 2), str((top + bottom) // 2))
    print("Pressed", pattern, flush=True)
    return pattern


def version():
    return re.search(rb"versionName=(\S+)", adb("shell", "dumpsys", "package", APP))[1].decode()


def expect(wanted):
    if version() != wanted:
        raise SystemExit(f"Expected {wanted}, but {version()} is installed.")


def offer(number):
    (TRIAL / "releases").write_text(json.dumps(
        [{"tag_name": number, "draft": False, "prerelease": False, "body": "- A change"}]))


def open_app():
    adb("shell", "monkey", "-p", APP, "-c", "android.intent.category.LAUNCHER", "1")


def leave_settings():
    """Android's page for allowing it stays under whatever comes next."""
    for _ in range(8):
        seen = [text for text, _, _ in parts()]
        if seen and "Install unknown apps" not in seen:
            return
        if seen:
            adb("shell", "input", "keyevent", "BACK")
        time.sleep(3)


# A slow emulator says that its own home screen hangs, over everything else.
adb("shell", "settings", "put", "global", "hide_error_dialogs", "1")
offer("0.3.1")
subprocess.Popen(
    [sys.executable, "-m", "http.server", "8000", "--bind", "127.0.0.1", "-d", TRIAL],
    stderr=open("server.log", "w"))
adb("reverse", "tcp:8000", "tcp:8000")
adb("install", str(TRIAL / "old/null9-android.apk"))
expect("0.3.0")
open_app()
press(r"^Check$")
press(r"^Null9 0\.3\.1 is out$")
press(r"^Update$")
press(r"^Install update$")

# The first time, Android asks whether this app may install others at all.
press(r"^Cancel$", r"^CANCEL$")
wait(r"^Install update$")
shot("after no")
expect("0.3.0")
print("ok: after a no, the app offers the update again")

press(r"^Install update$")
press(r"^Settings$", r"^SETTINGS$")
press(r"^Allow from this source$")
time.sleep(2)
leave_settings()
wait(r"^Update$", r"^UPDATE$", r"^Install update$")
shot("after allowing")

# Leave Android's question open, and come back.
adb("shell", "input", "keyevent", "HOME")
time.sleep(3)
open_app()
time.sleep(3)
shot("after coming back")
if press(r"^Update$", r"^UPDATE$", r"^Install update$") == r"^Install update$":
    press(r"^Update$", r"^UPDATE$")
print("ok: the question can be left open")
for _ in range(60):
    if version() == "0.3.1":
        break
    time.sleep(2)
expect("0.3.1")
shot("installed")
time.sleep(3)
open_app()
time.sleep(5)
leave_settings()
if not parts() or adb("shell", "pidof", APP, check=False) == b"":
    open_app()
press(r"^Updates$")
wait(r"You have Null9 0\.3\.1")
shot("updated")
print("ok: the app updated itself to 0.3.1")

offer("0.3.2")
press(r"^Check for updates$")
press(r"^Update$")
press(r"^Install update$")
if wait(r"^Update$", r"^UPDATE$", r"signed with another key")[0] != r"signed with another key":
    press(r"^Update$", r"^UPDATE$")
wait(r"signed with another key")
shot("other key refused")
expect("0.3.1")
print("ok: Android refuses a file signed with another key, and the app says so")
