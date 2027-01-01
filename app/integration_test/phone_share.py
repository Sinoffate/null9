"""Runs phone_share_test.dart on an Android phone or emulator, and presses what a person would.

Usage: python3 phone_share.py <folder for screenshots>. ../README.md says what it needs.
"""

import os
import pathlib
import re
import subprocess
import sys
import threading
import time

APP = "io.github.sinoffate.null9"
HERE = pathlib.Path(__file__).parent
FOLDER = pathlib.Path(sys.argv[1])
failures = []
one_at_a_time = threading.Lock()


def adb(*command, timeout=30):
    done = subprocess.run(
        ["adb", *command], capture_output=True, timeout=timeout, check=False
    )
    return done.stdout.decode(errors="replace")


def shell(command):
    return adb("shell", command)


def picture(name):
    done = subprocess.run(
        ["adb", "exec-out", "screencap", "-p"], capture_output=True, check=False
    )
    (FOLDER / f"{int(time.time())}-{name}.png").write_bytes(done.stdout)


def watch():
    """Shows where a test hangs."""
    while True:
        time.sleep(25)
        picture("now")


def on_screen():
    """Each text on the screen, with the middle of where it stands."""
    shell("uiautomator dump /sdcard/ui.xml")
    found = {}
    for node in re.findall(r"<node [^>]*>", shell("cat /sdcard/ui.xml")):
        text = re.search(r' text="([^"]*)"', node)[1]
        text = text or re.search(r' content-desc="([^"]*)"', node)[1]
        left, top, right, bottom = map(
            int, re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', node).groups()
        )
        if text:
            found[text.lower()] = ((left + right) // 2, (top + bottom) // 2)
    return found


def press(*texts, tries=15):
    """Presses the first of the texts that is there."""
    seen = {}
    for _ in range(tries):
        seen = on_screen()
        for text in texts:
            if text.lower() in seen:
                x, y = seen[text.lower()]
                shell(f"input tap {x} {y}")
                time.sleep(1)
                return
        time.sleep(1)
    picture("not-found")
    failures.append(f"None of {texts} on the screen, only {list(seen)}")


def agree_to_one_app():
    """Chooses an app, which Android then opens over Null9."""
    if "a single app" not in on_screen() and "share one app" not in on_screen():
        press("Entire screen", "Share entire screen")
        press("A single app", "Share one app")
    picture("question")
    press("Start now", "Start", "Share screen", "Next")
    time.sleep(2)
    picture("choice")
    press("Settings")
    time.sleep(3)


def expect_a_microphone():
    """Android gives an app silence when it may not listen from where it is."""
    front = shell("dumpsys activity activities | grep -i ResumedActivity")
    if "com.android.settings/" not in front:
        failures.append(f"The chosen app is not in front, but {front}")
    service = shell(f"dumpsys activity services {APP} | grep -i types=")
    types = re.search(r"types=(?:0x)?([0-9a-fA-F]+)", service)
    # 0x80 is the microphone.
    if not types or not int(types[1], 16) & 0x80:
        failures.append(f"The service has no microphone: {service}")
    records = shell("dumpsys audio | grep -i 'silenced' | tail -5")
    print(front, service, records, sep="\n")
    if not records.strip() or "not silenced" not in records.strip().splitlines()[-1]:
        failures.append("The microphone is silent beside another app")


def agree():
    picture("question")
    # Android 14 has the choice of a single app only on some phones.
    whole_screen_only, one_app = {"start now"}, {"a single app", "share one app"}
    for _ in range(15):
        seen = whole_screen_only.union(one_app).intersection(on_screen())
        if seen:
            break
        time.sleep(1)
    if seen & one_app:
        press("A single app", "Share one app")
        press("Entire screen", "Share entire screen")
    press("Start now", "Start", "Share screen", "Next")


def stop():
    shell("cmd statusbar expand-notifications")
    time.sleep(2)
    picture("notification")
    if "stop sharing" not in on_screen():
        # Older versions of Android show the button only once the notification is pulled open.
        x, y = on_screen()["you are sharing your screen"]
        shell(f"input swipe {x} {y} {x} {y + 500} 600")
        time.sleep(1)
    press("Stop sharing")
    shell("cmd statusbar collapse")


def turn(rotation):
    shell("settings put system accelerometer_rotation 0")
    shell(f"settings put system user_rotation {rotation}")


def allow():
    for permission in ("RECORD_AUDIO", "POST_NOTIFICATIONS"):
        shell(f"pm grant {APP} android.permission.{permission}")


def expect_no_service():
    time.sleep(3)
    if "isForeground=true" in shell(f"dumpsys activity services {APP}"):
        failures.append("The service still runs after the call")


def home():
    shell("input keyevent KEYCODE_HOME")
    time.sleep(2)
    print(shell(f"dumpsys activity services {APP} | grep -i foreground"))


def move():
    """Keeps something moving, because Android sends no pictures of a still screen."""
    for _ in range(12):
        shell("input swipe 500 1500 500 500 400")
        shell("input swipe 500 500 500 1500 400")


def unlock():
    shell("input keyevent KEYCODE_WAKEUP")
    shell("wm dismiss-keyguard")


STEPS = {
    "allow": allow,
    "agree": agree,
    "agree to one app": agree_to_one_app,
    "expect a microphone": expect_a_microphone,
    "refuse": lambda: press("Cancel"),
    "home": home,
    "move": move,
    "sideways": lambda: (turn(1), shell("am start -a android.settings.SETTINGS")),
    "upright": lambda: turn(0),
    "open": lambda: shell(f"am start -n {APP}/.MainActivity"),
    "stop": stop,
    "lock": lambda: shell("input keyevent KEYCODE_SLEEP"),
    "unlock": unlock,
    "expect no service": expect_no_service,
}


def follow(lines):
    """Prints what the test says, and does what it asks for."""
    for line in lines:
        print(line, end="", flush=True)
        step = line.strip().partition("PLEASE ")[2]
        if step in STEPS:
            threading.Thread(target=do, args=[step], daemon=True).start()


def do(step):
    try:
        with one_at_a_time:
            STEPS[step]()
            picture(step.replace(" ", "-"))
    except Exception as problem:  # noqa: BLE001 - whatever it is, the run has failed
        failures.append(f"{step}: {problem!r}")


FOLDER.mkdir(parents=True, exist_ok=True)
threading.Thread(target=watch, daemon=True).start()
names = ["NULL9_TEST_SERVER", "NULL9_TEST_TOKEN_A", "NULL9_TEST_TOKEN_B"]
test = subprocess.Popen(
    # The usual output holds everything back until a test has ended.
    ["flutter", "test", "-r", "expanded", "integration_test/phone_share_test.dart"]
    + [f"--dart-define={name}={os.environ[name]}" for name in names],
    cwd=HERE.parent,
    stdout=subprocess.PIPE,
    text=True,
    errors="replace",
)
follow(test.stdout)
test.wait()
for failure in failures:
    print("FAILED:", failure)
sys.exit(test.returncode or bool(failures))
