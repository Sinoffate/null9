"""Downloads the recordings and outlines, and checks that all files are the ones we measured."""

import csv
import hashlib
import io
import urllib.request
import zipfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

HERE = Path(__file__).resolve().parent.parent
SAVED = HERE / "files"
MASKS = "https://storage.googleapis.com/openimages/v5"
RECORDINGS = (
    "https://raw.githubusercontent.com/intel-iot-devkit/sample-videos/"
    "57978890822836f2b4743852f04f62fc511757e4"
)
PEOPLE = {
    "head-pose-face-detection-female.mp4":
        "e9290821ac0e0a186e8f5cae5e3b56e8062921642d46a5f65f1ca5b311811fc5",
    "head-pose-face-detection-male.mp4":
        "994ca625f091d1422b93d97a4bd67c4de1e5ed7064c9079a68cd7526c96bfd68",
}


def is_right(data, sha256):
    return hashlib.sha256(data).hexdigest() == sha256


def download(address):
    for attempt in range(4):
        try:
            with urllib.request.urlopen(address, timeout=60) as answer:
                return answer.read()
        except OSError:
            if attempt == 3:
                raise


def save(name, data, sha256):
    if not is_right(data, sha256):
        raise SystemExit(f"{name} is not the file that we measured")
    (SAVED / name).write_bytes(data)


def missing(name, sha256):
    file = SAVED / name
    return not file.exists() or not is_right(file.read_bytes(), sha256)


def listed():
    with open(HERE / "pictures.csv", newline="") as file:
        return list(csv.DictReader(file))


def get_all():
    """Makes sure that everything is there, and gives the list of photos."""
    SAVED.mkdir(exist_ok=True)
    rows = listed()
    photos = [row for row in rows if missing(f"{row['id']}.jpg", row["sha256"])]
    if photos:
        names = "".join(f"{row['set']}/{row['id']}\n" for row in photos)
        (SAVED / "photos.txt").write_text(names)
        raise SystemExit(
            f"{len(photos)} photos are missing, or not the ones that we measured. The README says"
            " how to get them. files/photos.txt has their names."
        )
    wanted = [(f"{RECORDINGS}/{name}", name, sha256) for name, sha256 in PEOPLE.items()]
    # The masks come in archives, by the first letter of the photo.
    archives = {}
    for row in rows:
        if row["mask"] and missing(row["mask"], row["mask_sha256"]):
            archives.setdefault((row["set"], row["id"][0]), []).append(row)

    def get(one):
        address, name, sha256 = one
        if missing(name, sha256):
            save(name, download(address), sha256)

    def unpack(archive):
        part, letter = archive
        data = download(f"{MASKS}/{part}-masks/{part}-masks-{letter}.zip")
        with zipfile.ZipFile(io.BytesIO(data)) as opened:
            for row in archives[archive]:
                save(row["mask"], opened.read(row["mask"]), row["mask_sha256"])

    with ThreadPoolExecutor(8) as pool:
        list(pool.map(get, wanted))
        list(pool.map(unpack, archives))
    return rows
