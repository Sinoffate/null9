"""The voices to download, fetched once and refused if they do not match a checksum."""

import hashlib
import os
import tarfile
import urllib.request
import zipfile
from pathlib import Path

CACHE = Path(os.environ.get("XDG_CACHE_HOME", Path.home() / ".cache")) / "null9-voice-trial"
MODELS = "https://github.com/k2-fsa/sherpa-onnx/releases/download/"

# Name: address, SHA-256.
ARCHIVES = {
    "kokoro": (
        MODELS + "tts-models/kokoro-multi-lang-v1_0.tar.bz2",
        "554078e536e7f426be00f3bda601307dbc26b3baa3607af962abe61fe167c25c",
    ),
    "supertonic": (
        MODELS + "tts-models/sherpa-onnx-supertonic-3-tts-int8-2026-05-11.tar.bz2",
        "82fa96f91c4ef8abaae3a14a3f4153facf88bed821d1f7331cec2700f432c427",
    ),
    "pocket": (
        MODELS + "tts-models/sherpa-onnx-pocket-tts-int8-2026-01-26.tar.bz2",
        "f4da7c7bd465f7b91e89191487fe90504396a51d6f0bcf94d0787633e2657293",
    ),
    # Only its word list is read. None of its code runs.
    "misaki": (
        "https://files.pythonhosted.org/packages/py3/m/misaki/misaki-0.9.4-py3-none-any.whl",
        "90e2eeb169786c014c429e5058d2ea6bcd02d651f2a24450ba6c9ffc0f8da15a",
    ),
    # Writes down what a voice said, to count the words that it heard wrong.
    "whisper": (
        MODELS + "asr-models/sherpa-onnx-whisper-small.en.tar.bz2",
        "0cdba2b8aaab69e04847f3427cc9709574112e67913a1a84b7fec3a8729faa9a",
    ),
}


def digest(path):
    with open(path, "rb") as file:
        return hashlib.file_digest(file, "sha256").hexdigest()


def fetch(name):
    """The folder with the files of `name`, downloaded if it is not there yet."""
    folder = CACHE / name
    if folder.is_dir():
        return folder
    address, expected = ARCHIVES[name]
    CACHE.mkdir(parents=True, exist_ok=True)
    archive = CACHE / f"{name}.part"
    urllib.request.urlretrieve(address, archive)
    if digest(archive) != expected:
        archive.unlink()
        raise ValueError(f"{address} does not match its checksum")
    unpacked = CACHE / f"{name}.unpacked"
    if address.endswith(".whl"):
        with zipfile.ZipFile(archive) as file:
            file.extractall(unpacked)
    else:
        with tarfile.open(archive) as file:
            file.extractall(unpacked, filter="data")
    archive.unlink()
    unpacked.rename(folder)
    return folder


def find(name, file):
    """The path of one file of `name`, which must have been fetched before."""
    found = sorted((CACHE / name).rglob(file))
    if not found:
        raise FileNotFoundError(f"{file} of {name}. Run once with --download")
    return str(found[0])
