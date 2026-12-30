"""Tries the app on a TV emulator with only the keys of a remote. Never merged."""
import base64, json, re, subprocess, sys, time, urllib.request

APP = "io.github.sinoffate.null9"
PASSWORD = "long enough password"
failures = []


def adb(*a):
    return subprocess.run(["adb", *a], capture_output=True, timeout=90).stdout


def sh(c):
    return adb("shell", c).decode(errors="replace")


def shot(name):
    raw = adb("exec-out", "screencap", "-p")
    jpg = subprocess.run(["convert", "-", "-resize", "960x", "-quality", "70", "jpg:-"], input=raw, capture_output=True).stdout
    print(f"PICTURE {name}")
    print(base64.encodebytes(jpg).decode())
    print("END PICTURE", flush=True)


def key(*names, wait=1.2):
    for n in names:
        sh(f"input keyevent KEYCODE_{n}")
        time.sleep(wait)


def texts():
    sh("uiautomator dump /sdcard/ui.xml")
    xml = sh("cat /sdcard/ui.xml")
    out = []
    for node in re.findall(r"<node [^>]*>", xml):
        get = lambda a: (re.search(rf' {a}="([^"]*)"', node) or [None, ""])[1]
        t = get("text") or get("content-desc")
        if t:
            out.append((t, get("focused") == "true"))
    return out


def keyboard():
    return "mInputShown=true" in sh("dumpsys input_method")


def close():
    time.sleep(1)
    if keyboard():
        key("BACK", wait=2)
    else:
        print("no keyboard to close")


def tap(what):
    sh("uiautomator dump /sdcard/ui.xml")
    for node in re.findall(r"<node [^>]*>", sh("cat /sdcard/ui.xml")):
        if f'"{what}"' in node:
            a, b, c, d = map(int, re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', node).groups())
            sh(f"input tap {(a + c) // 2} {(b + d) // 2}")
            time.sleep(4)
            return
    print("nothing called", what)


def say(name):
    seen = texts()
    print(f"SEEN {name}: focused={[t for t, f in seen if f]} all={[t for t, _ in seen]}", flush=True)
    shot(name)
    return [t for t, _ in seen]


def check(what, ok):
    print(("OK " if ok else "FAILED ") + what, flush=True)
    if not ok:
        failures.append(what)


def call(method, path, token=None, body=None):
    r = urllib.request.Request("http://127.0.0.1:8080/api/v1" + path, method=method, data=json.dumps(body or {}).encode(), headers={"Content-Type": "application/json", **({"Authorization": f"Bearer {token}"} if token else {})})
    return json.load(urllib.request.urlopen(r, timeout=20))


def prepare(code):
    token = call("POST", "/setup", body={"code": code, "username": "ann", "password": PASSWORD, "display_name": "Ann"})["token"]
    server = call("POST", "/servers", token, {"name": "Couch"})["id"]
    for name, kind in [("general", "text"), ("Lounge", "voice"), ("Games", "voice")]:
        call("POST", f"/servers/{server}/channels", token, {"name": name, "kind": kind})


def main(code):
    prepare(code)
    print(sh("getprop ro.build.version.release; wm size; wm density; getprop ro.product.cpu.abilist; pm list features"))
    print(sh(f"cmd package query-activities --brief -a android.intent.action.MAIN -c android.intent.category.LEANBACK_LAUNCHER"))
    check("the app is in the list that the TV menu uses", APP in sh("cmd package query-activities --brief -a android.intent.action.MAIN -c android.intent.category.LEANBACK_LAUNCHER"))
    key("HOME", wait=4)
    say("home")
    # A tap would put Android into touch mode, which swallows the next key.
    key("DPAD_UP", "DPAD_RIGHT", wait=2)
    say("apps")
    key("HOME", wait=3)
    sh(f"monkey -p {APP} -c android.intent.category.LEANBACK_LAUNCHER 1")
    time.sleep(15)
    seen = say("started")
    check("the question about updates shows", "Check for new versions?" in seen)
    key("DPAD_DOWN", wait=2)
    say("question")
    key("DPAD_CENTER", wait=3)
    seen = texts()
    check("the remote answers it", all("Check for" not in t for t, _ in seen) and any("Join" in t for t, _ in seen))
    key("DPAD_DOWN", wait=3)
    say("address")
    check("the keyboard opens", keyboard())
    sh("input text 'http://127.0.0.1:8080'")
    close()
    say("address-typed")
    key("DPAD_CENTER", wait=3)
    check("the middle button opens the keyboard again", keyboard())
    close()
    key("DPAD_DOWN", wait=3)
    sh("input text ann")
    close()
    key("DPAD_DOWN", wait=3)
    sh("input text 'long%senough%spassword'")
    close()
    say("filled")
    # The nearest button below is the second one.
    key("DPAD_DOWN", "DPAD_LEFT", wait=2)
    say("on-button")
    key("DPAD_CENTER", wait=8)
    seen = say("signed-in")
    check("signed in", any("Lounge" in t for t in seen))
    for n, k in enumerate(["DPAD_DOWN"] * 8 + ["DPAD_RIGHT"] * 3 + ["DPAD_UP"] * 2):
        key(k)
        print(n, k, [t for t, f in texts() if f], flush=True)
    say("moved")
    # Onto the voice channel, wherever the focus is now.
    if keyboard():
        key("BACK")
    for k in ["DPAD_DOWN"] * 14 + ["DPAD_UP"] * 14:
        now = [t for t, f in texts() if f]
        if any("Lounge" in t for t in now):
            break
        key(k, wait=0.6)
        if keyboard():
            key("BACK")
    say("on-voice-channel")
    check("the remote reaches the voice channel", any("Lounge" in t for t, f in texts() if f))
    key("DPAD_CENTER", wait=8)
    say("joining")
    key("BACK", wait=3)
    say("after-back")
    check("still running", sh(f"pidof {APP}").strip() != "")


main(sys.argv[1])
print("FAILURES", failures)
sys.exit(bool(failures))
