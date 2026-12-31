"""Runs a reader over the made-up screenshots and counts the words it finds.

A word counts only if it is whole and right, because that is how the server's search finds words.

    python3 compare.py grey <folder with pictures>          make grey copies for the readers
    python3 compare.py score <folder> <output of a reader>  count the words
    python3 compare.py run <folder> <reader> [options...] <folder with models>
"""

import json
import re
import statistics
import subprocess
import sys
from pathlib import Path


def grey(folder: Path) -> None:
    from PIL import Image

    (folder / "grey").mkdir(exist_ok=True)
    for entry in json.loads((folder / "words.json").read_text()):
        source = folder / entry["file"]
        Image.open(source).convert("L").save(folder / "grey" / f"{source.stem}.pgm")


def words(text: str) -> set[str]:
    return {w.lower() for w in re.findall(r"[^\W_]+", text)}


def found(wanted: list[str], text: str) -> list[str]:
    seen = words(text)
    return [w for w in wanted if w.lower() in seen]


def score(folder: Path, output: str) -> dict:
    lines = [json.loads(line) for line in output.splitlines() if line.startswith("{")]
    read = {re.split(r"[/\\]", x["file"])[-1].split(".")[0]: x for x in lines if "file" in x}
    kinds, times, missed = {}, [], []
    for entry in json.loads((folder / "words.json").read_text()):
        name = entry["file"].split(".")[0]
        result = read.get(name)
        if result is None:
            raise SystemExit(f"nothing was read from {name}")
        hits = found(entry["words"], result.get("text", ""))
        kinds.setdefault(entry["kind"], []).append(len(hits))
        times.append(result["ms"])
        missed.append((len(hits), name, entry["layout"], entry["font"], entry["size"], [w for w in entry["words"] if w not in hits]))
    every = [n for some in kinds.values() for n in some]
    times.sort()
    return {
        "of 10": round(statistics.mean(every), 2),
        **{kind: round(statistics.mean(n), 2) for kind, n in kinds.items()},
        "pictures with 8 or more": sum(n >= 8 for n in every),
        "middle ms": round(statistics.median(times)),
        "95th ms": times[int(len(times) * 0.95) - 1],
        "slowest ms": times[-1],
        "over 3 s": sum(t > 3000 for t in times),
        "start ms": next(x["loaded_ms"] for x in lines if "loaded_ms" in x),
        "peak MB": round(next(x["peak_kb"] for x in lines if "peak_kb" in x) / 1024),
        "worst": sorted(missed)[:8],
    }


def main() -> None:
    what, folder = sys.argv[1], Path(sys.argv[2])
    if what == "grey":
        grey(folder)
        return
    if what == "score":
        output = Path(sys.argv[3]).read_text(encoding="utf-8")
    else:
        pictures = sorted(str(p) for p in (folder / "grey").glob("*.pgm"))
        output = subprocess.run([*sys.argv[3:], *pictures], check=True, capture_output=True, encoding="utf-8").stdout
    result = score(folder, output)
    worst = result.pop("worst")
    print(json.dumps(result))
    if "-v" in sys.argv[:1] or what == "score":
        for line in worst:
            print("  ", *line)


if __name__ == "__main__":
    main()
