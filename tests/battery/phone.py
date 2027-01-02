"""Says what a real phone's battery lost, from what Android writes down by itself.

usage: phone.py begin    with the phone on the cable, just before it is unplugged
       phone.py end      as soon as it is on the cable again

It needs only Python and adb. It changes nothing on the phone but the start of Android's own battery
statistics, and sends nothing anywhere. It names no other app."""

import subprocess
import sys

APP = "io.github.sinoffate.null9"


def adb(*command):
    try:
        done = subprocess.run(["adb", *command], capture_output=True, text=True,
                              encoding="utf-8", errors="replace")
    except FileNotFoundError:
        sys.exit("adb is not installed, or not in the PATH.")
    if done.returncode:
        sys.exit(f"adb: {done.stderr.strip() or done.stdout.strip()}")
    return done.stdout


def shell(command):
    return adb("shell", command)


def level():
    for line in shell("dumpsys battery").splitlines():
        name, _, value = line.strip().partition(": ")
        if name == "level":
            return int(value)
    return None


def _numbers(fields):
    found = []
    for one in fields:
        try:
            found.append(float(one))
        except ValueError:
            found.append(None)
    return found


def read(text, uid):
    """What Android wrote down since `begin`. Each line names what it is about, and then gives
    numbers in a fixed order. See BatteryStats.java in Android."""
    whole, app, rest = {}, {}, 0.0
    for line in text.splitlines():
        fields = line.strip().split(",")
        # "l" is for everything since the last reset.
        if len(fields) < 5 or fields[2] != "l":
            continue
        whose, what, values = fields[1], fields[3], fields[4:]
        numbers = _numbers(values)
        if what == "bt" and len(numbers) > 8:
            whole.update(minutes=numbers[1] / 60000, awake=numbers[2] / 60000,
                         dark=numbers[6] / 60000, capacity=numbers[8] or None)
        elif what == "dc" and len(numbers) > 5:
            whole.update(mah=numbers[4], dark_mah=numbers[5])
        elif what == "m" and len(numbers) > 4:
            whole.update(radio=numbers[4] / 60000)
        elif what == "pwi" and len(numbers) > 1 and numbers[1] is not None and values[0] == "uid":
            if whose == uid:
                app["mah"] = app.get("mah", 0) + numbers[1]
            else:
                rest += numbers[1]
        elif whose == uid and what == "cpu" and len(numbers) > 1:
            app["work"] = (numbers[0] + numbers[1]) / 1000
        elif whose == uid and what == "nt" and len(numbers) > 7:
            app["bytes"] = sum(numbers[:4])
            app["packets"] = sum(numbers[4:8])
    return {"whole": whole, "app": app, "others mah": rest}


def _say(value, unit, digits=1):
    return "Android does not say" if value is None else f"{value:.{digits}f} {unit}"


def report(found, now, model):
    """Lines to put on the issue."""
    whole, app = found["whole"], found["app"]
    minutes = whole.get("minutes") or 0
    if minutes < 1:
        return ["The phone was not off the cable for a minute since `begin`."]
    hours = minutes / 60
    mah, capacity = whole.get("mah") or None, whole.get("capacity")
    per_hour = None if mah is None else mah / hours
    share = None if per_hour is None or not capacity else per_hour / capacity * 100
    work = app.get("work")
    lines = [
        f"- Phone: {model}",
        f"- Without the cable: {minutes:.0f} minutes, {whole['dark']:.0f} of them with the screen off",
        f"- The battery is at {now} % now" if now is not None else "- Level unknown",
        f"- The whole phone used: {_say(mah, 'mAh', 0)}, in an hour {_say(per_hour, 'mAh', 0)}"
        + ("" if share is None else f", {share:.1f} % of a full battery"),
        f"- The phone was awake for {whole['awake'] / minutes * 100:.0f} % of the time",
        f"- Null9's work: {_say(None if work is None else work / minutes / 60 * 1000, 'ms in each second')}",
        "- Null9's packets: "
        + _say(None if "packets" not in app else app["packets"] / minutes / 60, "in each second"),
        f"- Android's guess for Null9: {_say(app.get('mah'), 'mAh')}, and for everything else that is "
        f"no part of Android's screen or radio: {found['others mah']:.1f} mAh",
    ]
    if whole["dark"] < minutes * 0.95:
        lines.append("- **The screen was on for a part of this, so don't compare it with the others.**")
    return lines


def _uid():
    for line in shell(f"cmd package list packages -U {APP}").splitlines():
        name, _, uid = line.strip().removeprefix("package:").partition(" uid:")
        if name == APP:
            return uid.split(",")[0]
    sys.exit("Null9 is not installed on this phone.")


def main(what):
    uid = _uid()
    if what == "begin":
        shell("dumpsys batterystats --reset")
        print(f"The battery is at {level()} %. Unplug the phone now, and turn its screen off.")
        return
    now = level()
    model = shell("getprop ro.product.model; getprop ro.build.version.release").split("\n")
    print("\n".join(report(read(shell("dumpsys batterystats --checkin"), uid), now,
                           f"{model[0].strip()}, Android {model[1].strip()}")))


if __name__ == "__main__":
    if len(sys.argv) != 2 or sys.argv[1] not in ("begin", "end"):
        sys.exit(__doc__)
    main(sys.argv[1])
