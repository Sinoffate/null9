"""Makes odd pictures by chance out of the real ones, to look for crashes. For a reader built with AddressSanitizer.

    python3 odd.py <folder with grey pictures> <folder for the odd ones> <how many> <seed>
"""

import random
import sys
from pathlib import Path

from PIL import Image, ImageFilter


def main() -> None:
    sources, out = sorted(Path(sys.argv[1]).glob("*.pgm")), Path(sys.argv[2])
    chance = random.Random(int(sys.argv[4]))
    out.mkdir(parents=True, exist_ok=True)
    for i in range(int(sys.argv[3])):
        picture = Image.open(chance.choice(sources))
        w, h = chance.choice([1, 2, 3, 7, 31, 64, 200, 500]), chance.choice([1, 2, 3, 7, 31, 64, 200, 500])
        x, y = chance.randrange(max(1, picture.width - w)), chance.randrange(max(1, picture.height - h))
        picture = picture.crop((x, y, x + w, y + h))
        for _ in range(chance.randrange(3)):
            what = chance.randrange(5)
            if what == 0:
                picture = picture.rotate(chance.uniform(0, 360), expand=True)
            elif what == 1:
                picture = picture.resize((max(1, int(picture.width * chance.uniform(0.2, 4))), max(1, int(picture.height * chance.uniform(0.2, 4)))))
            elif what == 2:
                picture = Image.blend(picture, Image.frombytes("L", picture.size, chance.randbytes(picture.width * picture.height)), chance.random())
            elif what == 3:
                picture = picture.point(lambda v, t=chance.randrange(256): 255 * (v > t))
            elif picture.width > 9 and picture.height > 9:
                picture = picture.filter(ImageFilter.FIND_EDGES)
        picture.save(out / f"{i:05}.pgm")


if __name__ == "__main__":
    main()
