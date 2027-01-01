"""python -m blurscore photos|rooms|empty|letters [folder for pictures of the worst cases]"""

import sys
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

import cv2
import numpy as np

from . import effect, files, letters, scenes

KINDS = ["wide", "square"]
STEP = 8


def row(name, results):
    shows, patch, lost = np.array(results).T
    print(
        f"| {name} | {len(results)} | {np.mean(patch >= effect.PATCH):.0%} "
        f"| {np.mean(patch >= effect.LARGE):.1%} | {shows.mean():.1%} | {lost.mean():.1%} |"
    )


def header():
    print("| | Pictures | Clear patch | Large one | Of the room | Person gone |")
    print("| --- | --- | --- | --- | --- | --- |")


def keep_worst(folder, name, results, pictures, masks, count=6):
    if not folder:
        return
    folder.mkdir(parents=True, exist_ok=True)
    for at in sorted(range(len(results)), key=lambda at: -results[at][1])[:count]:
        gone = masks[at] < 128
        shown = pictures[at].copy()
        shown[gone] = shown[gone] // 4
        cv2.imwrite(str(folder / f"{name}-{at}.jpg"), np.hstack([pictures[at], shown]))


def photos(folder):
    header()
    rows = files.get_all()
    for kind in KINDS:
        for use in ["person", "holds"]:
            results = []
            for one in (one for one in rows if one["use"] == use):
                picture = cv2.imread(str(files.SAVED / f"{one['id']}.jpg"))
                scale = 720 / max(picture.shape[:2])
                size = [int(length * scale) // 2 * 2 for length in picture.shape[1::-1]]
                picture = cv2.resize(picture, size, interpolation=cv2.INTER_AREA)
                person = cv2.imread(str(files.SAVED / one["mask"]), cv2.IMREAD_GRAYSCALE)
                person = (cv2.resize(person, size) > 127).astype(np.uint8)
                masks = effect.run([picture], "mask", kind)
                results.append(effect.leak(masks[0], person))
                keep_worst(folder, f"{kind}-{one['id']}", results[-1:], [picture], masks)
            row(f"{kind}, {use}", results)


def in_room(job):
    """One person in some of the rooms, in every way."""
    name, other, rooms, folder = job
    person = scenes.people(files.SAVED / name, STEP)
    second = scenes.people(files.SAVED / other, STEP * 10)
    random = np.random.default_rng(1)
    found, seconds, large = {}, {}, {}
    for number, file in enumerate(rooms):
        behind = scenes.room(files.SAVED / file)
        some = person[number :: len(rooms)]
        usual = [scenes.put_into(behind, picture, mask) for picture, mask in some]
        masks = [mask for _, mask in some]
        crowded, others = [], []
        for at, (picture, mask) in enumerate(some):
            small, place = scenes.far_behind(*second[at % len(second)], at / len(some))
            crowded.append(
                scenes.put_into(scenes.put_into(behind, small, place), picture, mask)
            )
            others.append(place * (1 - mask))
        ways = {
            "usual light": usual,
            "little light": [scenes.darken(picture, random) for picture in usual],
            "someone behind": crowded,
        }
        for kind in KINDS:
            for way, pictures in ways.items():
                kept = effect.run(pictures, "mask", kind)
                results = [effect.leak(one, mask) for one, mask in zip(kept, masks)]
                keep_worst(
                    folder, f"{kind}-{way}-{Path(name).stem[-6:]}-{number}", results, pictures, kept, 1
                )
                found.setdefault((kind, way), []).extend(results)
                if way == "usual light":
                    large[kind, file] = np.mean([patch >= effect.LARGE for _, patch, _ in results])
                if way == "someone behind":
                    seconds.setdefault(kind, []).extend(
                        effect.shown(one, place) >= 0.2 for one, place in zip(kept, others)
                    )
    return found, seconds, large


def rooms(folder):
    backgrounds = [f"{row['id']}.jpg" for row in files.get_all() if row["use"] == "room"]
    names = list(files.PEOPLE)
    jobs = [
        (names[at % 2], names[1 - at % 2], backgrounds[at::4], folder) for at in range(4)
    ]
    header()
    with ProcessPoolExecutor() as pool:
        parts, seconds, large = zip(*pool.map(in_room, jobs))
    for kind, way in parts[0]:
        row(f"{kind}, {way}", sum((part[kind, way] for part in parts), []))
    print()
    for kind in KINDS:
        share = np.mean(sum((part[kind] for part in seconds), []))
        print(f"{kind}: a fifth or more of the one behind shows in {share:.0%} of the pictures")
        rooms_with = {
            file: f"{share:.0%}"
            for part in large for (which, file), share in part.items() if which == kind and share
        }
        print(f"{kind}: rooms with a large patch in usual light, and how often: {rooms_with}")


def empty(folder):
    """Rooms that nobody is in, as when the person goes for a coffee."""
    rows = [row for row in files.get_all() if row["use"] in ("room", "empty")]
    pictures = [scenes.room(files.SAVED / f"{row['id']}.jpg") for row in rows]
    nobody = np.zeros(pictures[0].shape[:2], np.uint8)
    header()
    for kind in KINDS:
        kept = effect.run(pictures, "mask", kind)
        results = [effect.leak(one, nobody) for one in kept]
        keep_worst(folder, f"{kind}-empty", results, pictures, kept)
        row(f"{kind}, nobody", results)


def read():
    for at, cells in enumerate(letters.table()):
        print("|", " | ".join(map(str, cells)), "|")
        if at == 0:
            print("|", " | ".join("---" for _ in cells), "|")


def main():
    what, *folder = sys.argv[1:] or [""]
    folder = Path(folder[0]) if folder else None
    if what == "photos":
        photos(folder)
    elif what == "rooms":
        rooms(folder)
    elif what == "empty":
        empty(folder)
    elif what == "letters":
        read()
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main()
