"""Presses the buttons of made-up wired headphones on an Android emulator.

It needs adb, a running emulator and the built apk. It prints what the trial wrote down. It
fails only if the button of a player doesn't arrive with the screen off, because that is
what Null9 needs most. Everything else is there to be read.
"""

import re
import subprocess
import sys
import time
import xml.etree.ElementTree as xml

APP = "io.github.sinoffate.null9.headsettrial"
KEYS = ["HEADSETHOOK", "MEDIA_PLAY_PAUSE", "MEDIA_PLAY", "MEDIA_PAUSE", "MUTE"]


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


def news(what, seconds=2):
    """What the trial wrote since the last time."""
    time.sleep(seconds)
    lines = re.findall(r"HeadsetTrial: (.*)", adb("logcat", "-d", "-s", "HeadsetTrial"))
    adb("logcat", "-c")
    print(f"\n{what}")
    for line in lines or ["(nothing)"]:
        print("   ", line.strip())
    return lines


def try_way(button):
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
            lines = news(f"{key}, screen {screen}: {shell(f'input keyevent {key}').strip()}")
            arrived[key, screen] = any(line.startswith("NOW") for line in lines)
        shell("input keyevent --longpress HEADSETHOOK")
        news(f"HEADSETHOOK held, screen {screen}")

    adb("emu", "gsm", "call", "5550100")
    news("The phone rings", 5)
    shell("input keyevent HEADSETHOOK")
    rung = news("HEADSETHOOK while it rings", 3)
    print("    state of the phone:", re.findall(r"mCallState=\d", shell("dumpsys telephony.registry")))
    shell("input keyevent HEADSETHOOK")
    news("HEADSETHOOK again", 3)
    print("    state of the phone:", re.findall(r"mCallState=\d", shell("dumpsys telephony.registry")))
    adb("emu", "gsm", "cancel", "5550100")
    news("The phone call is over", 5)
    shell("input keyevent HEADSETHOOK")
    news("HEADSETHOOK after it", 2)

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
    arrived, rung = try_way("As a player")
    try_way("As a phone call")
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
