"""Lets the phone of an Android emulator ring during a call of the trial.

It needs adb, a running emulator and the built apk. Null9 closes its microphone when Android
says that the phone rings or is in use, so this measures how soon Android says it, and how
soon it says that the phone is free. It fails if that is mostly too late, or if an answered
phone looks free in between for longer than Null9 waits. A single slow one is only printed,
because an emulator on a busy machine stands still now and then.
"""

import re
import statistics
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


def phone_did(what, since):
    """When the phone itself did [what], in seconds after [since]. Its network takes a while."""
    log = adb("logcat", "-d", "-v", "epoch", "-s", "Telecom")
    found = [float(at) - since - ahead() for at in re.findall(r"([\d.]+) .*" + what, log)]
    return next((at for at in found if at > 0), None)


def rings(wrong, took):
    at = time.time()
    act("call", NUMBER)
    time.sleep(5)
    began = phone_did("START_RINGER", at)
    busy = first(modes("It rings", at, 0), is_busy)
    if began is None or busy is None:
        wrong.append("nothing says that it rings")
        return
    print(f"    it began to ring after {began * 1000:.0f} ms, so Android took {(busy - began) * 1000:.0f} ms")
    took.append(busy - began)


def stops_ringing(wrong, took):
    at = act("cancel", NUMBER)
    time.sleep(5)
    ended = phone_did("SET_DISCONNECTED", at)
    free = first(modes("It stops", at, 0), lambda mode: not is_busy(mode))
    if ended is None or free is None:
        wrong.append("nothing says that it stopped ringing")
        return
    print(f"    it heard of that after {ended * 1000:.0f} ms, so Android took {(free - ended) * 1000:.0f} ms")
    took.append(free - ended)


def first(found, wanted):
    return next((at for at, mode in found if wanted(mode)), None)


def act(*words):
    at = time.time()
    adb("emu", "gsm", *words)
    return at


def main():
    wrong = []

    ringing, rested, hung_up = [], [], []

    def free(found, took):
        at = first(found, lambda mode: not is_busy(mode))
        if at is None:
            wrong.append("the phone is never free again")
        else:
            took.append(at)

    print("Android", shell("getprop ro.build.version.release").strip())
    adb("uninstall", APP)
    print(adb("install", "-g", sys.argv[1]).strip())
    adb("logcat", "-c")
    shell("input keyevent WAKEUP")
    shell("wm dismiss-keyguard")
    shell(f"am start -W -n {APP}/.MainActivity")
    tap("As a player")
    news("Beginning", 4)

    # An emulator that just started takes seconds for its first calls. Nobody's phone does.
    for _ in range(3):
        act("call", NUMBER)
        time.sleep(4)
        act("cancel", NUMBER)
        time.sleep(4)
    adb("logcat", "-c")

    for turn in range(3):
        print(f"\n===== {turn + 1}: rings, nobody answers =====")
        rings(wrong, ringing)
        stops_ringing(wrong, rested)

        print(f"\n===== {turn + 1}: answered =====")
        rings(wrong, ringing)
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
        free(over, hung_up)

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

    print("\n===== All of them =====")
    for what, took, limit in (
        ("Says that it rings", ringing, SOON),
        ("Free, nobody answered", rested, BACK),
        ("Free, hung up", hung_up, BACK),
    ):
        if not took:
            continue
        middle = statistics.median(took)
        print(f"{what}: mostly {middle:.2f} s, at worst {max(took):.2f} s, of {len(took)}")
        if middle > limit:
            wrong.append(f"{what}: {middle:.2f} s, not {limit:.1f} s")

    if wrong:
        sys.exit("Not as expected: " + "; ".join(wrong))


if __name__ == "__main__":
    main()
