"""Gives a reader pictures that are wrong, odd or full of letters, and says what it does.

    python3 broken.py <reader> [options...] <folder with models>
"""

import random
import subprocess
import sys
import tempfile
from pathlib import Path


def grey(width: int, height: int, pixels: bytes) -> bytes:
    return f"P5\n{width} {height}\n255\n".encode() + pixels


def cases() -> dict[str, bytes]:
    chance = random.Random(846)
    noise = chance.randbytes(1920 * 1080)
    return {
        "empty file": b"",
        "not a picture": chance.randbytes(5000),
        "cut short": grey(1920, 1080, noise[:100_000]),
        "no width": grey(0, 100, b""),
        "says it is huge": grey(2_000_000_000, 2_000_000_000, b"abc"),
        "one pixel": grey(1, 1, b"\0"),
        "one row": grey(8000, 1, noise[:8000]),
        "one column": grey(1, 8000, noise[:8000]),
        "all black": grey(1920, 1080, bytes(1920 * 1080)),
        "only noise": grey(1920, 1080, noise),
        "stripes": grey(1920, 1080, (b"\0\xff" * 960) * 1080),
        "squares": grey(1920, 1080, b"".join((b"\0" * 6 + b"\xff" * 6) * 160 if y // 6 % 2 else (b"\xff" * 6 + b"\0" * 6) * 160 for y in range(1080))),
        "wall of letters, 4K": letters(3840, 2160),
        "wall of letters, 8000 x 8000": letters(8000, 8000),
    }


def letters(width: int, height: int) -> bytes:
    from PIL import Image, ImageDraw, ImageFont

    chance = random.Random(1)
    picture = Image.new("L", (width, height), 255)
    draw = ImageDraw.Draw(picture)
    font = ImageFont.load_default(12)
    for y in range(0, height, 14):
        draw.text((0, y), " ".join("".join(chance.choices("abcdefghijklmnopqrstuvwxyz", k=6)) for _ in range(width // 40)), 0, font)
    return grey(width, height, picture.tobytes())


def main() -> None:
    with tempfile.TemporaryDirectory() as folder:
        for name, data in cases().items():
            file = Path(folder, "picture.pgm")
            file.write_bytes(data)
            try:
                run = subprocess.run([*sys.argv[1:], str(file)], capture_output=True, encoding="utf-8", timeout=300)
            except subprocess.TimeoutExpired:
                print(f"{name}: still busy after 5 minutes")
                continue
            lines = run.stdout.splitlines()
            print(f"{name}: ended with {run.returncode}; {' '.join(x[:150] for x in lines[1:]).replace(str(file), '')} {run.stderr[-200:].strip()}")


if __name__ == "__main__":
    main()
