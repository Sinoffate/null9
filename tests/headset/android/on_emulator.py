"""Presses the buttons of made-up wired headphones on an Android emulator.

It needs adb, a running emulator and the built apk. It prints what the trial wrote down. It
fails only if the button of a player doesn't arrive with the screen off, because that is
what Null9 needs most. Everything else is there to be read.
"""

import json
import re
import subprocess
import sys
import time
import xml.etree.ElementTree as xml

APP = "io.github.sinoffate.null9.headsettrial"

# What Android calls the buttons, and their numbers in Linux.
KEYS = {
    "HEADSETHOOK": 226,
    "MEDIA_PLAY_PAUSE": 164,
    "MEDIA_PLAY": 200,
    "MEDIA_PAUSE": 201,
    "MUTE": 248,
}


def adb(*words):
    done = subprocess.run(["adb", *words], capture_output=True, text=True, timeout=60)
    return done.stdout + done.stderr


def shell(command):
    return adb("shell", command)


def tap(text, tries=10):
    page = xml.Element("none")
    for _ in range(tries):
        shell("uiautomator dump /sdcard/window.xml")
        try:
            page = xml.fromstring(shell("cat /sdcard/window.xml"))
        except xml.ParseError:
            time.sleep(1)
            continue
        for node in page.iter("node"):
            if node.get("text") == text:
                left, top, right, bottom = map(int, re.findall(r"\d+", node.get("bounds")))
                shell(f"input tap {(left + right) // 2} {(top + bottom) // 2}")
                return
        time.sleep(1)
    print([node.get("text") for node in page.iter("node") if node.get("text")])
    sys.exit(f'There is no "{text}" on the screen')


def ahead():
    """How many seconds the clock of the emulator is ahead."""
    best = (9.0, 0.0)
    for _ in range(5):
        before = time.time()
        there = float(shell("date +%s.%N"))
        after = time.time()
        # The shorter the way, the less it can be wrong.
        best = min(best, (after - before, there - (before + after) / 2))
    return best[1]


def news(what, seconds=2, since=None):
    """What the trial wrote since the last time, and how long after [since]."""
    time.sleep(seconds)
    if since is not None:
        since += ahead()
    log = adb("logcat", "-d", "-v", "epoch", "-s", "HeadsetTrial")
    lines = re.findall(r"([\d.]+) .*HeadsetTrial: (.*)", log)
    adb("logcat", "-c")
    print(f"\n{what}")
    for at, line in lines:
        after = "" if since is None else f"  [{(float(at) - since) * 1000:.0f} ms]"
        print("   ", line.strip() + after)
    if not lines:
        print("    (nothing)")
    return [line for _, line in lines]


class WiredHeadphones:
    """Buttons on a device that Android takes for a real one.

    `input keyevent` is no stand-in: with the screen off, Android drops those keys.
    """

    def __init__(self):
        self.program = subprocess.Popen(["adb", "shell", "uinput", "-"], stdin=subprocess.PIPE, text=True)
        # 100 allows a kind of event, and 101 a key.
        allowed = [{"type": 100, "data": [1]}, {"type": 101, "data": list(KEYS.values())}]
        self._send(
            command="register", name="Trial headphones", vid=1, pid=1, bus="usb", configuration=allowed
        )
        time.sleep(3)

    def _send(self, **command):
        self.program.stdin.write(json.dumps({"id": 1, **command}) + "\n")
        self.program.stdin.flush()

    def press(self, key, held=0.05):
        """Answers when it went down."""
        at = time.time()
        for is_down in 1, 0:
            self._send(command="inject", events=[1, KEYS[key], is_down, 0, 0, 0])
            if is_down:
                time.sleep(held)
        return at


def phone_state():
    states = re.findall(r"mCallState=(\d)", shell("dumpsys telephony.registry"))
    return [("quiet", "rings", "in a call")[int(state)] for state in states]


def is_awake():
    return "mWakefulness=Awake" in shell("dumpsys power")


def try_way(button, wired):
    print(f"\n===== {button} =====")
    shell("input keyevent WAKEUP")
    shell("wm dismiss-keyguard")
    shell(f"am start -W -n {APP}/.MainActivity")
    tap(button)
    news("Beginning", 4)
    arrived = {}
    for screen in "on", "off":
        if screen == "off":
            shell("input keyevent SLEEP")
            # Long enough that Android has put the app in the background.
            news("The screen goes off", 10)
        for key in KEYS:
            if screen == "off" and is_awake():
                shell("input keyevent SLEEP")
                time.sleep(2)
            lines = news(f"{key}, screen {screen}", since=wired.press(key))
            arrived[key, screen] = any(line.startswith("NOW") for line in lines)
        news(f"HEADSETHOOK held, screen {screen}", since=wired.press("HEADSETHOOK", 1.5))

    adb("emu", "gsm", "call", "5550100")
    news("The phone rings", 5)
    rung = news("HEADSETHOOK while it rings", 3, wired.press("HEADSETHOOK"))
    print("    the phone:", phone_state())
    news("HEADSETHOOK again", 3, wired.press("HEADSETHOOK"))
    print("    the phone:", phone_state())
    adb("emu", "gsm", "cancel", "5550100")
    news("The phone call is over", 5)
    news("HEADSETHOOK after it", 2, wired.press("HEADSETHOOK"))

    shell("input keyevent WAKEUP")
    shell("wm dismiss-keyguard")
    shell(f"am start -W -n {APP}/.MainActivity")
    tap("End")
    news("Ending")
    return arrived, rung


def main():
    print("Android", shell("getprop ro.build.version.release").strip())
    adb("uninstall", APP)
    print(adb("install", "-g", sys.argv[1]).strip())
    adb("logcat", "-c")
    wired = WiredHeadphones()
    arrived, rung = try_way("As a player", wired)
    try_way("As a phone call", wired)
    wrong = [
        f"{key} with the screen {screen}"
        for (key, screen), came in arrived.items()
        if key in ("HEADSETHOOK", "MEDIA_PLAY_PAUSE") and not came
    ]
    if any(line.startswith("NOW") for line in rung):
        wrong.append("a press while the phone rang changed the microphone")
    if wrong:
        sys.exit("Not as expected, as a player: " + ", ".join(wrong))


if __name__ == "__main__":
    main()
