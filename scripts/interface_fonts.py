"""Makes the fonts of the special interfaces in app/fonts/.

Needs fonttools 4.60 or newer with brotli, in an environment of its own:

    python3 -m venv /tmp/fonts && /tmp/fonts/bin/pip install fonttools brotli
    /tmp/fonts/bin/python scripts/interface_fonts.py

It downloads each font from the npm registry, checks its hash, and joins the parts for the
letters we ship into one file. Nothing runs from the downloads.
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
    (
        "old-standard-tt",
        "6.0.1",
        "7bda27356463160c2596328b0e9219ce54aa69e51a4754964c21468f60b89132",
        700,
        "OldStandardTT.ttf",
        None,
        "",
    ),
    (
        "oswald",
        "6.0.1",
        "da1638f400b12f844781b14a2dc1d0b1d185c637c8d4c9ca017988eb8be5382f",
        600,
        "Oswald.ttf",
        None,
        "",
    ),
    (
        "unifrakturcook",
        "6.0.0",
        "9af1c3e6e26d7d0cff5c4c2a3385072fea18abc3193c0479d7a5ef320c1fcdae",
        700,
        "Null9Masthead.ttf",
        # UnifrakturCook is a reserved name, and a copy with fewer letters may not have it.
        "Null9 Masthead",
        "",
    ),
]


def package(name: str, version: str, sha256: str) -> tarfile.TarFile:
    """Downloads a package and checks that it is the one we looked at."""
    url = f"{REGISTRY}/{name}/-/{name}-{version}.tgz"
    with urllib.request.urlopen(url, timeout=60) as answer:
        data = answer.read()
    actual = hashlib.sha256(data).hexdigest()
    if actual != sha256:
        raise SystemExit(f"{url} has the hash {actual}, not {sha256}")
    return tarfile.open(fileobj=io.BytesIO(data))


def rename(font: TTFont, family: str) -> None:
    """Gives the font another name wherever it says one."""
    for record in font["name"].names:
        if record.nameID in (1, 3, 4, 16):
            record.string = family
        elif record.nameID == 6:
            record.string = family.replace(" ", "")


def main() -> None:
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
        # The same files give the same font every time.
        font["head"].created = font["head"].modified = 0
        font.recalcTimestamp = False
        font.save(FONTS / file)
        licence = files.extractfile("package/LICENSE").read()
        (FONTS / f"OFL-{file.split('.')[0]}.txt").write_bytes(licence)
        print(f"{file}: {(FONTS / file).stat().st_size} bytes")


if __name__ == "__main__":
    main()
