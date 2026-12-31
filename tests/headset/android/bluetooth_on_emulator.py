"""Presses the buttons of made-up Bluetooth headphones on an Android emulator.

It needs what on_emulator.py needs, and bumble. See headphones.py. It prints what the trial
wrote down, and fails only if the headphones don't connect.
"""

import subprocess
import sys
import threading
import time
from pathlib import Path

from headphones import NAME
from on_emulator import APP, adb, news, phone_state, shell, tap


class Headphones:
    def __init__(self):
        self.lines = []
        self.program = subprocess.Popen(
            [sys.executable, "-u", str(Path(__file__).with_name("headphones.py"))],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
        )
        threading.Thread(target=self._read, daemon=True).start()

    def _read(self):
        for line in self.program.stdout:
            print("    headphones:", line.rstrip(), flush=True)
            self.lines.append(line.strip())

    def wait_for(self, text, seconds=30):
        end = time.monotonic() + seconds
        while time.monotonic() < end:
            if text in self.lines:
                return True
            time.sleep(0.5)
        return False

    def press(self, button, seconds=4):
        at = time.time()
        self.program.stdin.write(button + "\n")
        self.program.stdin.flush()
        return news(f"Headphones: {button}", seconds, at)


def pair(headphones):
    if not headphones.wait_for("on"):
        sys.exit("The headphones did not start")
    shell("svc bluetooth enable")
    time.sleep(3)
    shell("am start -W -a android.settings.BLUETOOTH_SETTINGS")
    tap("Pair new device")
    tap(NAME, tries=30)
    tap("Pair", tries=15)
    if not headphones.wait_for("ready for calls"):
        sys.exit("Android did not connect to the headphones")
    headphones.wait_for("ready for player buttons", 15)


def try_way(button, headphones):
    print(f"\n===== {button}, with Bluetooth headphones =====")
    shell("input keyevent WAKEUP")
    shell("wm dismiss-keyguard")
    shell(f"am start -W -n {APP}/.MainActivity")
    tap(button)
    news("Beginning", 6)
    shell("input keyevent SLEEP")
    news("The screen goes off", 5)
    for press in "hangup", "hangup", "play", "pause", "redial":
        headphones.press(press)
    adb("emu", "gsm", "call", "5550100")
    news("The phone rings", 5)
    print("    the phone:", phone_state())
    headphones.press("answer")
    print("    the phone:", phone_state())
    headphones.press("hangup")
    print("    the phone:", phone_state())
    adb("emu", "gsm", "cancel", "5550100")
    news("The phone call is over", 5)
    headphones.press("hangup")
    shell("input keyevent WAKEUP")
    shell("wm dismiss-keyguard")
    shell(f"am start -W -n {APP}/.MainActivity")
    tap("End")
    news("Ending")


def main():
    headphones = Headphones()
    pair(headphones)
    adb("logcat", "-c")
    try_way("As a player", headphones)
    try_way("As a phone call", headphones)


if __name__ == "__main__":
    main()
