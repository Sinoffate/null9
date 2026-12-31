"""Plays a stream on two devices whose clocks differ, and follows picture and sound.

hour.py <folder with trial and room> <folder for results> [seconds]

The first device's clock is exact. The second one runs 150 millionths fast, and so does a third
one, which gets the same sound from a player that does not follow the clock.
"""

import json
import os
import subprocess
import sys
import time
from pathlib import Path

import numpy as np

import run
import sounds

RATE = run.RATE
FAST = float(os.environ.get("FAST", 150))
DEVICES = {"first": 0, "second": FAST, "plain": FAST}
BEEP = 2000


def beeps(path, begin, ppm):
    """When each beep began to play, in seconds of the machine's clock."""
    rate = RATE * (1 + ppm / 1e6)
    sound = np.memmap(path, np.int16, "r").reshape(-1, 2)[:, 0]
    size = RATE // 1000
    found, place, was_loud = [], 0, True
    for start in range(0, len(sound) - RATE * 60, RATE * 60):
        part = sound[start: start + RATE * 60].astype(np.float32).reshape(-1, size)
        # How loud each millisecond is. The tone below the beep is 26 dB quieter.
        loud = np.abs(part).max(axis=1) > 0.15 * 32768
        for place in np.flatnonzero(loud):
            at = begin + (start + place * size) / rate
            if not found or at - found[-1][1] > 1:
                found.append([at, at])
            found[-1][1] = at
    return np.array([first for first, _ in found])


def silences(path, seconds):
    """How often the device got nothing for 5 ms or more, after the first 20 seconds."""
    sound = np.memmap(path, np.int16, "r").reshape(-1, 2)[:, 0]
    size = RATE // 200
    part = sound[20 * RATE: int(seconds - 20) * RATE]
    quiet = np.array([not piece.any() for piece in np.split(part[: len(part) // size * size],
                                                           len(part) // size)])
    return int(np.sum(quiet[1:] & ~quiet[:-1]))


def main():
    tools, results = (Path(p).resolve() for p in sys.argv[1:3])
    seconds = int(sys.argv[3]) if len(sys.argv) > 3 else 3600
    folder = results / "hour"
    folder.mkdir(parents=True, exist_ok=True)
    sounds.make(results / "sounds")
    modules = [
        run.pactl("load-module", "module-pipe-sink", f"sink_name=hour.{device}",
                  f"file={folder}/{device}", "format=s16le", "rate=48000", "channels=2").strip()
        for device in DEVICES
    ]
    modules.append(
        run.pactl("load-module", "module-pipe-source", "source_name=hour.microphone",
                  f"file={folder}/microphone", "format=s16le", "rate=48000", "channels=1").strip())
    try:
        room = subprocess.Popen(
            [tools / "room", folder, str(seconds + 8), "keep_echo=0",
             *[f"{device}=1" for device in DEVICES],
             *[f"{device}_ppm={ppm}" for device, ppm in DEVICES.items()]])
        time.sleep(0.5)
        subprocess.run(
            [tools / "trial", f"out={folder}/call", f"seconds={seconds}", "told=both", "picture",
             "also-first", f"stream={results}/sounds/beeps.raw", "second=hour.second",
             "plain=hour.plain"],
            check=True, stdout=subprocess.DEVNULL,
            env=os.environ | {"PULSE_SINK": "hour.first", "PULSE_SOURCE": "hour.microphone"})
        room.wait()
    finally:
        for module in modules:
            subprocess.run(["pactl", "unload-module", module], check=False)
    report(folder, seconds)


def report(folder, seconds):
    entries = run.log(folder / "call.log")
    begin = float((folder / "room.log").read_text().split()[0])
    flashes = np.array([at for at, what, _ in entries if what == "flash"])
    found = {}
    for device, ppm in DEVICES.items():
        heard = beeps(folder / f"{device}.raw", begin, ppm)
        # How much later the sound comes than the picture, for each flash.
        late = np.array([
            (at, (heard[np.argmin(np.abs(heard - at))] - at) * 1000) for at in flashes
            if len(heard) and np.abs(heard - at).min() < 1
        ])
        minutes = (late[:, 0] - begin) / 60
        ends = minutes.max()
        spans = [(1, 3), (ends / 2 - 1, ends / 2 + 1), (ends - 2, ends)]
        found[device] = {
            "beeps": len(late),
            "sound after picture, ms": [
                round(float(np.median(late[(minutes >= a) & (minutes <= b), 1])), 1)
                for a, b in spans
            ],
            "least and most after the first minute": [
                round(float(edge(late[minutes > 1, 1])), 1) for edge in (np.min, np.max)
            ],
            "silences": silences(folder / f"{device}.raw", seconds),
        }
    for name in ("gaps", "jumps", "plain_gaps", "plain_jumps"):
        found[name] = run.values(entries, name)[-1]
    speeds = run.values(entries, "speed_ppm")
    found["speed, millionths"] = round(float(np.mean(speeds[len(speeds) // 2:])), 1)
    found["held, ms, middle"] = round(float(np.median(run.values(entries, "held_ms"))), 1)
    print(json.dumps(found, indent=1))
    (folder / "results.json").write_text(json.dumps(found, indent=1))


if __name__ == "__main__":
    main()
