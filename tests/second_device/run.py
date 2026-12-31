"""Runs one or more scenes of the trial on Linux and prints what the others would hear.

run.py <folder with trial and room> <folder for results> [scene ...]
"""

import json
import os
import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import numpy as np
from scipy.signal import correlate

import sounds

RATE = 48000
SECONDS = 48
PERSON = (26, 42)

# Where the stream plays, what the echo removal is told, and what differs in the room.
# The voice of the other person always plays on the first device, a headset that the microphone
# doesn't hear, except in "today".
HEADSET = {"first_volume": 0}
SPEAKER = {"second_volume": 0.6}
SCENES = {
    # Nobody else is heard: how the microphone sounds at best.
    "alone": dict(trial=["told=both"], room=HEADSET, silent=True),
    # As in the app now: everything on one speaker.
    "today": dict(trial=[], room={"first_volume": 0.6}, one_device=True),
    "no voice": dict(trial=["told=both"], room=SPEAKER, no_voice=True),
    "not told": dict(trial=["told=nothing"], room=SPEAKER),
    "told both": dict(trial=["told=both"], room=SPEAKER),
    "told second": dict(trial=["told=second"], room=SPEAKER),
    "no removal": dict(trial=["told=nothing", "removal=off"], room=SPEAKER),
    # Harder rooms.
    "told, clocks differ": dict(
        trial=["told=both"], room=SPEAKER | {"second_ppm": 150, "microphone_ppm": -100}),
    **{f"told, clocks differ {i}": dict(
        trial=["told=both"], room=SPEAKER | {"second_ppm": 150, "microphone_ppm": -100})
       for i in range(3)},
    **{f"today, clocks differ {i}": dict(
        trial=[], room={"first_volume": 0.6, "first_ppm": 150, "microphone_ppm": -100},
        one_device=True) for i in range(3)},
    "told, 100 ms late": dict(trial=["told=both"], room=SPEAKER | {"second_late_ms": 100}),
    "told, 200 ms late": dict(trial=["told=both"], room=SPEAKER | {"second_late_ms": 200}),
    "told, 400 ms late": dict(trial=["told=both"], room=SPEAKER | {"second_late_ms": 400}),
    "told, bad speaker": dict(trial=["told=both"], room=SPEAKER | {"bends": 1}),
    "today, bad speaker": dict(trial=[], room={"first_volume": 0.6, "bends": 1}, one_device=True),
    # A stream that is 10 dB quieter than the person who talks.
    "today, quiet": dict(trial=[], room={"first_volume": 0.2}, one_device=True),
    "not told, quiet": dict(trial=["told=nothing"], room={"second_volume": 0.2}),
    "told, quiet": dict(trial=["told=both"], room={"second_volume": 0.2}),
    "told second, quiet": dict(trial=["told=second"], room={"second_volume": 0.2}),
    "told, loud": dict(trial=["told=both"], room={"second_volume": 1.5}),
    "today, loud": dict(trial=[], room={"first_volume": 1.5}, one_device=True),
}


def pactl(*arguments):
    return subprocess.run(["pactl", *arguments], check=True, capture_output=True, text=True).stdout


def folder_of(results, name):
    return results / name.replace(" ", "_").replace(",", "")


def run(tools, results, name, scene, clean):
    folder = folder_of(results, name)
    folder.mkdir(parents=True, exist_ok=True)
    made = results / "sounds"
    (folder / "person.raw").write_bytes((made / "person.raw").read_bytes())
    prefix = folder.name
    devices = ["first"] if scene.get("one_device") else ["first", "second"]
    modules = [
        pactl("load-module", "module-pipe-sink", f"sink_name={prefix}.{device}",
              f"file={folder}/{device}", "format=s16le", "rate=48000", "channels=2").strip()
        for device in devices
    ]
    modules.append(
        pactl("load-module", "module-pipe-source", f"source_name={prefix}.microphone",
              f"file={folder}/microphone", "format=s16le", "rate=48000", "channels=1").strip())
    try:
        room = subprocess.Popen(
            [tools / "room", folder, str(SECONDS), f"person_from={PERSON[0]}",
             f"person_to={PERSON[1]}", *[f"{device}=1" for device in devices],
             *[f"{key}={value}" for key, value in scene["room"].items()]])
        time.sleep(0.5)
        call = [tools / "trial", f"out={folder}/call", f"seconds={SECONDS - 4}", *scene["trial"]]
        if not scene.get("silent"):
            call += [f"stream={made}/stream.raw"] + ([] if scene.get("no_voice") else [f"voice={made}/voice.raw"])
        if "second" in devices:
            call.append(f"second={prefix}.second")
        if clean:
            call.append("clean")
        subprocess.run(
            call, check=True, stdout=subprocess.DEVNULL,
            env=os.environ | {"PULSE_SINK": f"{prefix}.first",
                              "PULSE_SOURCE": f"{prefix}.microphone"})
        room.wait()
    finally:
        for module in modules:
            subprocess.run(["pactl", "unload-module", module], check=False)
    return folder


def read(path):
    return np.fromfile(path, np.int16) / 32768


def log(path):
    lines = [line.split() for line in path.read_text().splitlines()]
    return [(float(line[0]), line[1], float(line[2]) if len(line) > 2 else 0) for line in lines]


def values(entries, name):
    return [value for _, what, value in entries if what == name]


def level(sound):
    return 10 * np.log10(np.mean(sound**2) + 1e-10)


def loudest(sound, seconds=0.1):
    pieces = sound[: len(sound) // int(seconds * RATE) * int(seconds * RATE)]
    return 10 * np.log10(np.mean(pieces.reshape(-1, int(seconds * RATE)) ** 2, axis=1).max() + 1e-10)


def measure(folder):
    entries = log(folder / "call.log")
    begin = float((folder / "room.log").read_text().split()[0])
    when = {name: at - begin for at, name, _ in entries if name in ("heard_begins", "begins")}
    if values(entries, "heard_begins") != [RATE / 100]:
        raise ValueError(f"The microphone's sound is not at {RATE} Hz")
    heard = read(folder / "call.heard.raw")
    echo = read(folder / "echo.raw")

    def between(sound, start, end, begins=0.0):
        return sound[int((start - begins) * RATE): int((end - begins) * RATE)]

    def out(start, end):
        return between(heard, start, end, when["heard_begins"])

    calls = when["begins"]
    result = {
        "echo in the room": level(between(echo, 12, 25)),
        "heard": level(out(12, 25)),
        "heard, loudest 0.1 s": loudest(out(12, 25)),
        "first 3 s": level(out(calls + 0.5, calls + 3.5)),
    }
    person = read(folder / "person.raw")[: 8 * RATE]
    spoken = out(PERSON[0], PERSON[1] + 1)
    # The second time that the clip is spoken, once everything has settled.
    piece = spoken[8 * RATE - RATE // 2:]
    # The clip says the same words three times, so look only near the right place.
    late = int(np.argmax(correlate(piece[: len(person) + RATE], person, "valid", method="fft")))
    piece = piece[late: late + len(person)]
    result["speech score"] = sounds.sounds.score(np.column_stack([person, person]), piece)
    result["delay seen, ms"] = values(entries, "removal_delay_ms")[-5]
    for name in ("gaps", "jumps"):
        if found := values(entries, name):
            result[name] = found[-1]
    np.save(folder / "spoken.npy", piece)
    return result


def lost_speech(folder, alone):
    """The share of the person's speech that came out at least 10 dB quieter than alone."""
    size = RATE // 50
    there, best = (
        np.load(path / "spoken.npy")[: 8 * RATE // size * size].reshape(-1, size)
        for path in (folder, alone)
    )
    before, after = (10 * np.log10(np.mean(p**2, axis=1) + 1e-10) for p in (best, there))
    spoken = before > -40
    return float(np.mean(after[spoken] < before[spoken] - 10) * 100)


def main():
    tools, results = (Path(p).resolve() for p in sys.argv[1:3])
    clean = os.environ.get("CLEAN") == "1"
    names = sys.argv[3:] or list(SCENES)
    sounds.make(results / "sounds")
    # Two at once. More would disturb each other on four processors.
    with ThreadPoolExecutor(int(os.environ.get("AT_ONCE", 2))) as pool:
        folders = dict(zip(names, pool.map(
            lambda name: run(tools, results, name, SCENES[name], clean)
            if "MEASURE" not in os.environ else folder_of(results, name), names), strict=True))
    found = {name: measure(folder) for name, folder in folders.items()}
    if "alone" in folders:
        for name, folder in folders.items():
            found[name]["speech lost, %"] = lost_speech(folder, folders["alone"])
    (results / "results.json").write_text(json.dumps(found, indent=1))
    for name, result in found.items():
        print(name, json.dumps({key: round(value, 1) for key, value in result.items()}))


if __name__ == "__main__":
    main()
