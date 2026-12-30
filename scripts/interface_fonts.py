"""Makes the fonts of the special interfaces in app/fonts/.

Needs fonttools 4.60 or newer with brotli, in an environment of its own:

    python3 -m venv /tmp/fonts && /tmp/fonts/bin/pip install fonttools brotli
    /tmp/fonts/bin/python scripts/interface_fonts.py

It downloads each font from the npm registry or from Google Fonts, checks its hash, and makes
one file with the letters we ship. Nothing runs from the downloads.
"""

import hashlib
import io
import tarfile
import tempfile
import urllib.request
from pathlib import Path

from fontTools.merge import Merger
from fontTools.subset import Options, Subsetter
from fontTools.ttLib import TTFont
from fontTools.varLib.instancer import instantiateVariableFont

FONTS = Path(__file__).resolve().parent.parent / "app" / "fonts"
REGISTRY = "https://registry.npmjs.org/@fontsource"

# The parts that hold the letters of European languages, as far as a font has them.
LETTERS = ["latin", "latin-ext", "cyrillic", "cyrillic-ext", "extra"]

# Package, version, hash of the package, weight, file, family, and what is left out. The
# family is only changed where the licence keeps the name for the original.
WANTED = [
    (
        "pixelify-sans",
        "6.0.0",
        "d1a434c979853cf169f26463347f6ff2b3c656dec4f1ead5fea89c9e0581f765",
        500,
        "PixelifySans.ttf",
        None,
        # Its 5 looks like an S and its 2 like a Z, so numbers show in the app's font.
        "0123456789",
    ),
]

# Fonts with every weight in one file, which the packages above only have in pieces. Address
# below GOOGLE, hash of the file, first and last weight that we use, and our file. The
# address is not tied to a version, so the hash says whether it is still the same font.
GOOGLE = "https://raw.githubusercontent.com/google/fonts/main/ofl"
VARIABLE = [
    (
        "grenze/Grenze%5Bwght%5D.ttf",
        "04afa4836bcd41e1ff9867a0dc27d628d31ddec618ec67715c526ebc3cae92f4",
        500,
        700,
        "Grenze.ttf",
    ),
    (
        "grenzegotisch/GrenzeGotisch%5Bwght%5D.ttf",
        "701b299d8dc002a2b4bea2ff0f1272c0e4081a2835914354804565c410d0c637",
        500,
        900,
        "GrenzeGotisch.ttf",
    ),
]

# Letters and signs of European languages, for the fonts in VARIABLE.
EUROPEAN = [
    *range(0x20, 0x180),
    *range(0x218, 0x21C),
    *range(0x1E80, 0x1E86),
    *range(0x2010, 0x2027),
    0x2039,
    0x203A,
    0x20AC,
    0x2122,
]


def download(url: str, sha256: str) -> bytes:
    """Downloads a file and checks that it is the one we looked at."""
    with urllib.request.urlopen(url, timeout=60) as answer:
        data = answer.read()
    actual = hashlib.sha256(data).hexdigest()
    if actual != sha256:
        raise SystemExit(f"{url} has the hash {actual}, not {sha256}")
    return data


def package(name: str, version: str, sha256: str) -> tarfile.TarFile:
    """Downloads a package and checks that it is the one we looked at."""
    url = f"{REGISTRY}/{name}/-/{name}-{version}.tgz"
    return tarfile.open(fileobj=io.BytesIO(download(url, sha256)))


def rename(font: TTFont, family: str) -> None:
    """Gives the font another name wherever it says one."""
    for record in font["name"].names:
        if record.nameID in (1, 3, 4, 16):
            record.string = family
        elif record.nameID == 6:
            record.string = family.replace(" ", "")


def save(font: TTFont, file: str) -> None:
    """Writes the font so that the same input gives the same file every time."""
    font["head"].created = font["head"].modified = 0
    font.recalcTimestamp = False
    font.save(FONTS / file)
    print(f"{file}: {(FONTS / file).stat().st_size} bytes")


def make_variable() -> None:
    for address, sha256, first, last, file in VARIABLE:
        font = TTFont(io.BytesIO(download(f"{GOOGLE}/{address}", sha256)))
        font = instantiateVariableFont(font, {"wght": (first, last)})
        cut = Subsetter(Options(name_IDs=["*"], hinting=False))
        cut.populate(unicodes=EUROPEAN)
        cut.subset(font)
        save(font, file)


def main() -> None:
    make_variable()
    for name, version, sha256, weight, file, family, left_out in WANTED:
        files = package(name, version, sha256)
        known = set(files.getnames())
        with tempfile.TemporaryDirectory() as folder:
            parts = []
            for letters in LETTERS:
                inside = f"package/files/{name}-{letters}-{weight}-normal.woff2"
                if inside not in known:
                    continue
                font = TTFont(io.BytesIO(files.extractfile(inside).read()))
                font.flavor = None
                parts.append(str(Path(folder) / f"{letters}.ttf"))
                font.save(parts[-1])
            font = Merger().merge(parts) if len(parts) > 1 else TTFont(parts[0])
        if left_out:
            keep = set(font.getBestCmap()) - {ord(letter) for letter in left_out}
            cut = Subsetter(Options(layout_features=["*"], name_IDs=["*"]))
            cut.populate(unicodes=keep)
            cut.subset(font)
        if family:
            rename(font, family)
        save(font, file)
        licence = files.extractfile("package/LICENSE").read()
        (FONTS / f"OFL-{file.split('.')[0]}.txt").write_bytes(licence)


if __name__ == "__main__":
    main()
