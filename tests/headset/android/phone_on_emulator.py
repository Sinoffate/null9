"""Lets the phone of an Android emulator ring during a call of the trial.

It needs adb, a running emulator and the built apk. Null9 closes its microphone when Android
says that the phone rings or is in use, so this measures how soon Android says it, and how
soon it says that the phone is free. It fails if that is too late, or if an answered phone
looks free in between for longer than Null9 waits.
"""

import re
import sys
import time

from on_emulator import APP, adb, ahead, news, shell, tap

NUMBER = "5550100"
RINGS, IN_CALL = 1, 2

# The app has half a second in all to go quiet, and two to come back after SETTLE.
SOON = 0.5
SETTLE = 0.4
BACK = 2 - SETTLE


def modes(what, since, seconds):
    """When Android said how the phone plays sound, in seconds after [since]."""
    time.sleep(seconds)
    since += ahead()
    log = adb("logcat", "-d", "-v", "epoch", "-s", "HeadsetTrial")
    adb("logcat", "-c")
    found = [
        (float(at) - since, int(mode))
        for at, mode in re.findall(r"([\d.]+) .*HeadsetTrial: sound mode (\d)", log)
    ]
    print(f"{what}:", ", ".join(f"mode {mode} after {at * 1000:.0f} ms" for at, mode in found) or "nothing")
    return found


def is_busy(mode):
    return mode in (RINGS, IN_CALL)


def ring_begins(since):
    """When the phone began to ring, in seconds after [since]. Its network takes a while."""
    log = adb("logcat", "-d", "-v", "epoch", "-s", "Telecom")
    found = [float(at) - since - ahead() for at in re.findall(r"([\d.]+) .*START_RINGER", log)]
    return next((at for at in found if at > 0), None)


def rings(wrong):
    at = time.time()
    act("call", NUMBER)
    time.sleep(5)
    began = ring_begins(at)
    busy = first(modes("It rings", at, 0), is_busy)
    if began is None or busy is None:
        wrong.append("nothing says that it rings")
        return
    print(f"    it began to ring after {began * 1000:.0f} ms, so Android took {(busy - began) * 1000:.0f} ms")
    if busy - began > SOON:
        wrong.append(f"ringing: {busy - began:.2f} s, not {SOON} s")


def first(found, wanted):
    return next((at for at, mode in found if wanted(mode)), None)


def act(*words):
    at = time.time()
    adb("emu", "gsm", *words)
    return at


def main():
    wrong = []

    def check(what, at, limit):
        if at is None or at > limit:
            wrong.append(f"{what}: {'never' if at is None else f'{at:.2f} s'}, not {limit} s")

    print("Android", shell("getprop ro.build.version.release").strip())
    adb("uninstall", APP)
    print(adb("install", "-g", sys.argv[1]).strip())
    adb("logcat", "-c")
    shell("input keyevent WAKEUP")
    shell("wm dismiss-keyguard")
    shell(f"am start -W -n {APP}/.MainActivity")
    tap("As a player")
    news("Beginning", 4)

    for turn in range(3):
        print(f"\n===== {turn + 1}: rings, nobody answers =====")
        rings(wrong)
        over = modes("It stops", act("cancel", NUMBER), 5)
        check("free after ringing", first(over, lambda mode: not is_busy(mode)), BACK)

        print(f"\n===== {turn + 1}: answered =====")
        rings(wrong)
        at = time.time()
        shell("input keyevent CALL")
        answered = modes("Answered", at, 5)
        if not answered or not is_busy(answered[-1][1]):
            wrong.append("an answered phone looks free")
        for (begin, mode), (end, _) in zip(answered, answered[1:]):
            if not is_busy(mode) and end - begin > SETTLE:
                wrong.append(f"between ringing and talking it looked free for {end - begin:.2f} s")
        at = time.time()
        shell("input keyevent ENDCALL")
        over = modes("Hung up", at, 5)
        check("free after talking", first(over, lambda mode: not is_busy(mode)), BACK)

    # Only to be read: the phone may say something to the person first, such as with a tone.
    print("\n===== The other person hangs up =====")
    act("call", NUMBER)
    time.sleep(5)
    shell("input keyevent CALL")
    time.sleep(3)
    adb("logcat", "-c")
    modes("Hung up", act("cancel", NUMBER), 5)

    # Only to be read: Android may not say it before the person answers.
    print("\n===== Without a sound =====")
    shell("cmd audio set-ringer-mode SILENT")
    shell("media volume --stream 2 --set 0")
    print("ringer:", shell("settings get global mode_ringer").strip())
    modes("It rings", act("call", NUMBER), 5)
    at = time.time()
    shell("input keyevent CALL")
    modes("Answered", at, 5)
    modes("Hung up", act("cancel", NUMBER), 5)

    if wrong:
        sys.exit("Not as expected: " + "; ".join(wrong))


if __name__ == "__main__":
    main()
