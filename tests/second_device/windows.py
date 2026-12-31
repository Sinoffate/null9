"""The echo part of the trial on Windows, where one virtual cable is speaker and microphone.

windows.py <folder with trial.exe> <folder for results>

There is no room and no second device in it: the microphone gets all that plays, just as loud.
The stream still plays through a player of its own, of which WebRTC knows nothing.
"""

import json
import subprocess
import sys
from pathlib import Path

import numpy as np

import run
import sounds

SECONDS = 40
PERSON = 24
SCENES = {
    "alone": ["told=both", "second="],
    "no removal": ["told=nothing", "removal=off", "second=", "stream"],
    "today": ["told=nothing", "stream"],
    "not told": ["told=nothing", "second=", "stream"],
    "told both": ["told=both", "second=", "stream"],
}


def main():
    tools, results = (Path(p).resolve() for p in sys.argv[1:3])
    made = results / "sounds"
    sounds.make(made)
    person = np.fromfile(made / "person.raw", np.int16)
    np.repeat(person, 2).tofile(made / "person2.raw")
    for turn in range(1, 3):
        for name, options in SCENES.items():
            prefix = results / f"{name.replace(' ', '_')}{turn}"
            options = [f"stream={made}/stream.raw" if o == "stream" else o for o in options]
            subprocess.run([tools / "trial.exe", f"out={prefix}", f"seconds={SECONDS}",
                            f"person={made}/person2.raw", f"person-from={PERSON}", *options],
                           check=True)
            entries = run.log(Path(f"{prefix}.log"))
            begins = {what: at for at, what, _ in entries}
            rate = int(run.values(entries, "heard_begins")[0] * 100)
            heard = run.read(f"{prefix}.heard.raw")

            def out(start, end, heard=heard, rate=rate, begins=begins):
                late = begins["begins"] - begins["heard_begins"]
                return heard[int((start + late) * rate): int((end + late) * rate)]

            print(name, turn, json.dumps({
                "rate": rate,
                "heard": round(run.level(out(10, 23)), 1),
                "loudest": round(run.loudest(out(10, 23)), 1),
                "first 3 s": round(run.level(out(0.5, 3.5)), 1),
                "with the person": round(run.level(out(PERSON + 4, PERSON + 14)), 1),
                "delay seen, ms": run.values(entries, "removal_delay_ms")[-3],
                "gaps": run.values(entries, "gaps")[-1:],
                "jumps": run.values(entries, "jumps")[-1:],
                "speed": [round(v) for v in run.values(entries, "speed_ppm")[-1:]],
            }), flush=True)


if __name__ == "__main__":
    main()
