"""Holds what the AV1 filter read against what ffmpeg reads in the same streams.

compare_av1.py <folder with the streams> <folder that av1-filter-test wrote to>
"""

import re
import subprocess
import sys
from pathlib import Path

# "52          ref_frame_idx[0]                          001 = 1"
LINE = re.compile(r"^\[trace_headers[^]]*\] \d+ +(\S+) +[01]+ = (-?\d+)$")


def frames_of_ffmpeg(stream: Path) -> list[dict[str, int]]:
    run = subprocess.run(
        ["ffmpeg", "-hide_banner", "-i", str(stream)]
        + ["-c", "copy", "-bsf:v", "trace_headers", "-f", "null", "-"],
        capture_output=True,
        check=True,
        text=True,
    )
    frames: list[dict[str, int]] = []
    header: dict[str, int] = {}
    part = header
    for line in run.stderr.splitlines():
        if line.endswith("] Sequence Header"):
            part = header = {}
        elif line.endswith("] Frame Header"):
            part = dict(header)
            frames.append(part)
        elif line.endswith("] OBU header"):
            part = {}
        elif match := LINE.match(line):
            part[match[1]] = int(match[2])
    return frames


def main() -> int:
    streams, read = Path(sys.argv[1]), Path(sys.argv[2])
    wrong = 0
    compared: set[str] = set()
    names: set[str] = set()
    for stream in sorted(streams.glob("*.obu")):
        ours = [
            {name: int(value) for name, value in (pair.split("=") for pair in line.split())}
            for line in (read / f"{stream.name}.txt").read_text().splitlines()
        ]
        theirs = frames_of_ffmpeg(stream)
        if len(ours) != len(theirs) or not ours:
            print(f"WRONG: {stream.name}: {len(ours)} frames, and ffmpeg has {len(theirs)}")
            return 1
        for number, (own, other) in enumerate(zip(ours, theirs)):
            names |= own.keys()
            # ffmpeg only tells what stands in the frame, not what follows from it.
            for name in own.keys() & other.keys():
                compared.add(name)
                if own[name] != other[name]:
                    wrong += 1
                    print(
                        f"WRONG: {stream.name}, frame {number}: {name} is {own[name]},"
                        f" and ffmpeg has {other[name]}"
                    )
    # Without the numbers, as no stream uses all of them.
    missing = {re.sub(r"\[\d+\]", "", name) for name in names} - {
        re.sub(r"\[\d+\]", "", name) for name in compared
    }
    print(f"ffmpeg reads the same: {len(compared)} values compared")
    if missing:
        print(f"Not in any stream: {', '.join(sorted(missing))}")
    return 1 if wrong else 0


if __name__ == "__main__":
    sys.exit(main())
