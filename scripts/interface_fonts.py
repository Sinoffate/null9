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
    (
        "dotgothic16",
        "6.0.1",
        "fa527a85591cd6a59dea0c84ff0298f5c4e643ef8864355b475172437a30255a",
        400,
        "DotGothic16-Regular.ttf",
        None,
        "",
    ),
    (
        "zen-old-mincho",
        "6.0.1",
        "5ddcd11f3f8f6b0f7b84b4590989d1d10e9389bd66b6f7f72fa7cfcbb17e269b",
        500,
        "ZenOldMincho-Medium.ttf",
        None,
        "",
    ),
    (
        "chakra-petch",
        "6.0.2",
        "ee090e2083604af31b25438c6098d318c91a84d5a5cda8978b0b268f0a7f8496",
        600,
        "ChakraPetch.ttf",
        None,
        "",
    ),
]

# Fonts with every weight in one file, which the packages above only have in pieces. Address
# below GOOGLE, hash of the file, first and last weight that we use, and our file.
GOOGLE = (
    "https://raw.githubusercontent.com/google/fonts/"
    "d50d12f162efc7bde4ce60f64b03949c56c9f317/ofl"
)
VARIABLE = [
    (
        "baloo2/Baloo2%5Bwght%5D.ttf",
        "d47a6852548059b1db49a1319d06d499d546c3fa2237cf9eee9c43c8abb025c2",
        400,
        800,
        "Baloo2.ttf",
    ),
    (
        "grandstander/Grandstander%5Bwght%5D.ttf",
        "fbc7d1d934e6aa7842f7e8420cd833eca9eb123d61880075eec68751369e2f13",
        400,
        900,
        "Grandstander.ttf",
    ),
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
        # Read again, because the cut stumbles over what the step above leaves in memory.
        whole = io.BytesIO()
        font.save(whole)
        font = TTFont(whole)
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
        (FONTS / f"OFL-{file.split('.')[0].split('-')[0]}.txt").write_bytes(licence)


if __name__ == "__main__":
    main()
