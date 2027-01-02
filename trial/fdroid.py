"""Tries the list of test versions in the F-Droid app on an emulator. Never merged."""
import base64, re, subprocess, sys, time
from pathlib import Path

APP = "io.github.sinoffate.null9"
STORE = "org.fdroid.fdroid"
PRINT = Path("release/fdroid-test.sha256").read_text().strip().upper()
failures = []


def adb(*a, t=180):
    return subprocess.run(["adb", *a], capture_output=True, timeout=t).stdout


def sh(c):
    return adb("shell", c).decode(errors="replace")


def nodes():
    sh("uiautomator dump /sdcard/ui.xml")
    out = []
    for node in re.findall(r"<node [^>]*>", sh("cat /sdcard/ui.xml")):
        get = lambda a: (re.search(rf' {a}="([^"]*)"', node) or [None, ""])[1]
        label = get("text") or get("content-desc")
        if label:
            box = tuple(map(int, re.findall(r"\d+", get("bounds"))))
            out.append((label, box))
    return out


def say(name):
    seen = [label for label, _ in nodes()]
    print(f"SEEN {name}: {seen}", flush=True)
    raw = adb("exec-out", "screencap", "-p")
    jpg = subprocess.run(["convert", "-", "-resize", "400x", "-quality", "60", "jpg:-"], input=raw, capture_output=True).stdout
    print(f"PICTURE {name}\n{base64.encodebytes(jpg).decode()}END PICTURE", flush=True)
    return seen


def tap(*labels, wait=60):
    """Presses the first of these that shows up, and says which."""
    end = time.time() + wait
    while time.time() < end:
        here = nodes()
        for want in labels:
            for label, (a, b, c, d) in here:
                if label.lower() == want.lower():
                    sh(f"input tap {(a + c) // 2} {(b + d) // 2}")
                    print("PRESSED", label, flush=True)
                    time.sleep(3)
                    return label
        time.sleep(2)
    print("nothing called", labels)
    say("missing-" + labels[0].replace(" ", "-"))
    return None


def check(what, ok):
    print(("OK " if ok else "FAILED ") + what, flush=True)
    if not ok:
        failures.append(what)


def version():
    return (re.search(r"versionCode=(\d+)", sh(f"dumpsys package {APP}")) or [None, "0"])[1]


def wait_for(ok, seconds):
    end = time.time() + seconds
    while time.time() < end:
        if ok():
            return True
        time.sleep(3)
    return ok()


def installer():
    return sh(f"pm list packages -i {APP}").strip()


def install(word):
    """Presses Install or Update in F-Droid, and then Android's own question."""
    sh(f"am start -a android.intent.action.VIEW -d 'market://details?id={APP}' {STORE}")
    time.sleep(8)
    say("details-" + word)
    before = version()
    tap(word)
    for _ in range(3):
        if wait_for(lambda: version() != before, 20):
            break
        say("asked-" + word)
        tap(word, "Install", "Update", "Continue", "Settings", wait=10)
    return wait_for(lambda: version() != before, 120)


def main():
    # So that Android lets F-Droid install, as a person allows it once.
    sh(f"appops set {STORE} REQUEST_INSTALL_PACKAGES allow")
    sh(f"pm grant {STORE} android.permission.POST_NOTIFICATIONS")
    link = f"fdroidrepos://sinoffate.github.io/null9/fdroid/repo?fingerprint={PRINT}"
    sh(f"am start -a android.intent.action.VIEW -d '{link}' {STORE}")
    time.sleep(20)
    seen = say("add-the-list")
    check("F-Droid shows the list's name", any("Null9 test versions" in s for s in seen))
    tap("Add repository", "Add")
    time.sleep(15)
    say("added")

    check("F-Droid installs Null9", install("Install"))
    print("version", version(), installer())
    check("Android names F-Droid as what installed it", STORE in installer())
    sh(f"monkey -p {APP} -c android.intent.category.LAUNCHER 1")
    time.sleep(20)
    seen = say("null9-from-fdroid")
    check("Null9 starts", sh(f"pidof {APP}").strip() != "")
    check("Null9 doesn't ask about updates", not any("Check for new versions" in s for s in seen))

    sh(f"pm uninstall {APP}")
    print(adb("install", "/tmp/older.apk").decode())
    older = version()
    check("the older version is there, from a file", older != "0" and STORE not in installer())
    newer = install("Update")
    check(f"F-Droid updates it from {older} to {version()}", newer and int(version()) > int(older))
    check("F-Droid updates it from now on", STORE in installer())
    print("FAILURES", failures)
    sys.exit(bool(failures))


main()
