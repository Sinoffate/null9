"""Tries the widget with voice channels on an Android emulator. Never merged."""
import base64, os, re, subprocess, sys, time
import world as w

APP = "io.github.sinoffate.null9"
failures = []


def adb(*a):
    return subprocess.run(["adb", *a], capture_output=True, timeout=90).stdout


def sh(c):
    return adb("shell", c).decode(errors="replace")


def shot(name):
    raw = adb("exec-out", "screencap", "-p")
    jpg = subprocess.run(["convert", "-", "-resize", "540x", "-quality", "75", "jpg:-"], input=raw, capture_output=True).stdout
    print(f"PICTURE {name}\n{base64.encodebytes(jpg).decode()}END PICTURE", flush=True)


def nodes():
    sh("uiautomator dump /sdcard/ui.xml")
    out = []
    for node in re.findall(r"<node [^>]*>", sh("cat /sdcard/ui.xml")):
        get = lambda a: (re.search(rf' {a}="([^"]*)"', node) or [None, ""])[1]
        box = list(map(int, re.findall(r"\d+", get("bounds"))))
        for t in {get("text"), get("content-desc")} - {""}:
            out.append((t.replace("&#10;", "\n").replace("&amp;", "&"), box, get("class"), get("checked")))
    return out


def say(name, picture=True):
    seen = [n[0] for n in nodes()]
    print(f"SEEN {name}: {seen}", flush=True)
    if picture:
        shot(name)
    return seen


def check(what, ok):
    print(("OK " if ok else "FAILED ") + what, flush=True)
    if not ok:
        failures.append(what)
        shot("failed")


def find(what, tries=6):
    for _ in range(tries):
        now = nodes()
        for t, box, *_ in [n for n in now if n[0] == what] + now:
            if what in t:
                return (box[0] + box[2]) // 2, (box[1] + box[3]) // 2, box
        time.sleep(1.5)
    return None


def tap(what, wait=3, tries=6, scroll=0):
    at = find(what, 1 if scroll else tries)
    while not at and scroll:
        sh("input swipe 540 1700 540 900 400"); time.sleep(1); scroll -= 1
        at = find(what, 1)
    if not at:
        check(f"found {what!r}", False)
        say("missing", False)
        return False
    sh(f"input tap {at[0]} {at[1]}")
    time.sleep(wait)
    return True


def type_in(text):
    sh("input text '" + text.replace(" ", "%s") + "'"); time.sleep(1)


def fields():
    return [n[1] for n in nodes() if n[2] == "android.widget.EditText"]


def all_fields():
    sh("uiautomator dump /sdcard/ui.xml")
    out = []
    for node in re.findall(r"<node [^>]*>", sh("cat /sdcard/ui.xml")):
        if "android.widget.EditText" in node:
            out.append(list(map(int, re.findall(r"\d+", re.search(r'bounds="([^"]*)"', node)[1]))))
    return out


def widget_says(what, seconds):
    end = time.time() + seconds
    while time.time() < end:
        if any(what in n[0] for n in nodes()):
            return True
        time.sleep(3)
    return False


def must(what, ok):
    check(what, ok)
    if not ok:
        sys.exit("no use going on")


def main(code):
    world = w.World(code)
    world.put(Workshop=["Mako", "Tess", "Orrin", "Vee", "Zed"])
    print(sh("getprop ro.build.version.release; wm size; wm density"))
    check("the widget is not offered at first", "VoiceWidgetProvider" not in sh("dumpsys appwidget"))
    sh(f"pm grant {APP} android.permission.POST_NOTIFICATIONS"); sh(f"pm grant {APP} android.permission.RECORD_AUDIO")
    sh(f"dumpsys deviceidle whitelist +{APP}")
    sh(f"am start -n {APP}/.MainActivity"); time.sleep(15)
    say("started")
    if find("Check for new versions", 2):
        tap("Don\u2019t check")
    for index, text in enumerate(["http://127.0.0.1:8080", "ann", w.PASSWORD]):
        boxes = all_fields()
        if index >= len(boxes):
            say("fields-missing"); break
        a, b, c, d = boxes[index]
        sh(f"input tap {(a + c) // 2} {(b + d) // 2}"); time.sleep(2)
        type_in(text)
        if "mInputShown=true" in sh("dumpsys input_method"):
            sh("input keyevent KEYCODE_BACK"); time.sleep(1.5)
    say("filled")
    at = [n for n in nodes() if n[0] == "Join server"]
    if not at:
        sys.exit("no button to sign in")
    a, b, c, d = at[-1][1]
    sh(f"input tap {(a + c) // 2} {(b + d) // 2}"); time.sleep(8)
    check("signed in", any("Workshop" in t for t in say("signed-in")))
    tap("Null9 settings"); say("settings")
    tap("Updates", scroll=3); tap("Try what comes after 0.5.0", scroll=4); say("later")
    must("the widget is offered now", "VoiceWidgetProvider" in sh("dumpsys appwidget"))
    sh("input keyevent KEYCODE_BACK"); time.sleep(2)
    if not find("Notifications", 2):
        sh("input swipe 540 900 540 1700 400"); time.sleep(1)
    tap("Notifications"); tap("Notifications on this phone"); say("notifications")

    sh("input keyevent KEYCODE_HOME"); time.sleep(4); say("home")
    sh("input swipe 540 1000 540 1000 1500"); time.sleep(2); say("home-menu")
    tap("Widgets", 4); say("widget-list")
    if not find("Null9", 1):
        for _ in range(6):
            sh("input swipe 540 1800 540 900 300"); time.sleep(1)
            if find("Null9", 1): break
    tap("Null9", 3); sh("input swipe 540 1800 540 1000 800"); time.sleep(2); say("widget-offer")
    at = find("Voice channels widget", 2)
    if at:
        sh(f"input tap {at[0]} {at[2][1] + 150}"); time.sleep(2); say("widget-pressed")
        if any(n[0] in ("Add", "Add widget") for n in nodes()):
            tap("Add", 6)
        else:
            sh(f"input draganddrop {at[0]} {at[2][1] + 150} 540 900 3000"); time.sleep(6)
    seen = say("choose")
    must("the page to choose shows the channels", any("Workshop" in t for t in seen))
    tap("Workshop", 1); tap("Match 2", 1); say("chosen")
    tap("Add", 5)
    must("the widget says who is there", widget_says("Join Workshop, 5 people, Mako, Orrin, Tess and 2 more", 15))
    say("widget")
    world.put(**{"Match 2": ["Vee"]})
    start = time.time()
    check("it is right within a minute", widget_says("Join Match 2, 1 person, Vee", 65))
    print("took", round(time.time() - start), "seconds", flush=True)
    check("the room that emptied is empty", widget_says("Join Workshop, Nobody", 1))
    say("widget-later")
    # Asleep it asks nothing.
    sh("input keyevent KEYCODE_SLEEP"); time.sleep(5)
    world.put(Workshop=["Tess"]); time.sleep(70)
    sh("input keyevent KEYCODE_WAKEUP"); time.sleep(1); sh("wm dismiss-keyguard")
    start = time.time()
    check("it is right soon after unlocking", widget_says("Join Workshop, 1 person, Tess", 30))
    print("took", round(time.time() - start), "seconds", flush=True)
    # No connection.
    subprocess.run(["pkill", "-STOP", "null9-server"])
    time.sleep(170)
    check("it says how old it is", widget_says("As of", 60)); say("widget-old")
    subprocess.run(["pkill", "-CONT", "null9-server"])
    check("it recovers", widget_says("Join Workshop, 1 person, Tess", 90) and not find("As of", 1)); say("widget-back")
    # A stranger's intent joins nothing. A press does.
    channel = world.channels["Match 2"]
    sh(f"am start -n {APP}/.MainActivity -a {APP}.JOIN --es {APP}.SERVER {world.server} --es {APP}.CHANNEL {channel}"); time.sleep(6)
    seen = say("stranger")
    check("another app can't make it join", not any("Leave" in t or "Joining" in t or "Connecting" in t for t in seen))
    sh("input keyevent KEYCODE_HOME"); time.sleep(3)
    subprocess.run("grep -c 'call' /tmp/server.log", shell=True)
    tap("Join Workshop", 5); say("pressed")
    print(subprocess.run("grep -E 'channels/.*call' /tmp/server.log | tail -5", shell=True, capture_output=True).stdout.decode())
    sh("input keyevent KEYCODE_HOME"); time.sleep(3)
    # Numbers.
    sh(f"am start -n {APP}/.MainActivity"); time.sleep(3)
    for _ in range(4):
        if find("Null9 settings", 1): break
        sh("input keyevent KEYCODE_BACK"); time.sleep(2)
        if not find("Null9", 1): sh(f"am start -n {APP}/.MainActivity"); time.sleep(3)
    tap("Null9 settings"); tap("Notifications"); tap("Show numbers on your home screen")
    sh("input keyevent KEYCODE_HOME"); time.sleep(3)
    check("numbers in place of names", widget_says("Join Workshop, 1 person", 5) and not find("Tess", 1)); say("numbers")
    # Half an hour without a connection.
    subprocess.run(["pkill", "-STOP", "null9-server"])
    print(adb("root")); time.sleep(4); adb("reverse", "tcp:8080", "tcp:8080")
    sh("settings put global auto_time 0; date @$(( $(date +%s) + 1900 ))"); time.sleep(2)
    print(sh(f"am broadcast -n {APP}/.VoiceWidgetProvider -a {APP}.LOOK_AGAIN"))
    check("it no longer says who is there", widget_says("Join Workshop, Not known", 10) and bool(find("Since", 1))); say("unknown")
    subprocess.run(["pkill", "-CONT", "null9-server"])
    check("it is right again", widget_says("Join Workshop, 1 person", 100))
    sh(f"am start -n {APP}/.MainActivity"); time.sleep(3); sh("input keyevent KEYCODE_BACK"); time.sleep(2)
    tap("Account"); say("account"); tap("Sign out", scroll=3)
    if find("Sign out", 1): say("sign-out"); tap("Sign out")
    sh("input keyevent KEYCODE_HOME"); time.sleep(3)
    check("signed out", widget_says("Sign in to see who is there", 10)); say("signed-out")
    # The app is ended by the system: nothing old stays on the screen.
    print(sh("dumpsys alarm | grep -A3 LOOK_AGAIN | head -8"))
    sh(f"am force-stop {APP}"); time.sleep(3)


main(sys.argv[1])
print("FAILURES", failures)
sys.exit(bool(failures))
