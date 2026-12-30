"""Shows how big the published files are, and the largest parts of those it can open."""

import json
import sys
import tarfile
import zipfile
import zlib
from pathlib import Path

LARGEST = 10


def squeezed(stream):
    """How much a part takes in a download, by itself."""
    packer, total = zlib.compressobj(6), 0
    while piece := stream.read(1 << 20):
        total += len(packer.compress(piece))
    return total + len(packer.flush())


def parts(path):
    """The name, size and size in the download of everything in an archive."""
    if path.name.endswith(".tar.gz"):
        with tarfile.open(path) as archive:
            for entry in archive:
                if entry.isfile():
                    yield entry.name, entry.size, squeezed(archive.extractfile(entry))
    elif path.suffix == ".apk":
        with zipfile.ZipFile(path) as archive:
            for entry in archive.infolist():
                yield entry.filename, entry.file_size, entry.compress_size


def mb(size):
    return round(size / 1e6, 2)


def describe(path):
    found = sorted(parts(path), key=lambda part: -part[2])
    result = {"download_mb": mb(path.stat().st_size)}
    if found:
        result["unpacked_mb"] = mb(sum(size for _, size, _ in found))
        result["largest"] = {
            name: {"mb": mb(size), "in_download_mb": mb(packed)}
            for name, size, packed in found[:LARGEST]
        }
    return result


if __name__ == "__main__":
    print(json.dumps({Path(p).name: describe(Path(p)) for p in sys.argv[1:]}, indent=1))
