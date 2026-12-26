"""The voices and noises, fetched once and refused if they do not match a checksum."""

import hashlib
import io
import os
import urllib.request
import zipfile
from pathlib import Path

import numpy as np
from scipy.io import wavfile
from scipy.signal import butter, resample_poly, sosfiltfilt

RATE = 48000
FRAME = RATE // 100
CACHE = Path(os.environ.get("XDG_CACHE_HOME", Path.home() / ".cache")) / "null9-noise-tests"

VOICES = "https://github.com/facebookresearch/ears_dataset/releases/download/dataset/"
NOISES = (
    "https://raw.githubusercontent.com/karolpiczak/ESC-50/"
    "33c8ce9eb2cf0b1c2f8bcf322eb349b6be34dbb6/audio/"
)
SPEAKERS = ("p001", "p002", "p003", "p004")

# People reading, whispering and laughing, from the EARS dataset (CC BY-NC 4.0).
VOICE_SUMS = {
    "p001/rainbow_01_regular.wav":
        "2635dea5e6d8be41da640e4adfa7406d4db78f8b53e38caab78cb660c1cbc3f4",
    "p001/rainbow_02_whisper.wav":
        "3ac8ce7db33f22f2b74b1dcabf08841b9a316866cc8f6e2abb3ada2609aa2dd4",
    "p001/nonverbal_laughter_open.wav":
        "8c72468d854441b804a3792b310749d5c45db49fb7845136e3c91b73b4c5442b",
    "p002/rainbow_01_regular.wav":
        "bc69d045874045988e098d9d02e52c72f0f698c9527af185b8204a40fb84f2e8",
    "p002/rainbow_02_whisper.wav":
        "5f0d605f8e1bb21639afe72e8abab497ebc248310317f65f0221b7646ec8d5da",
    "p002/nonverbal_laughter_open.wav":
        "560322ba44be401541b6e3dc3afc4bee0607a98a5b79e642454a566c92d2ba42",
    "p003/rainbow_01_regular.wav":
        "1e059bd11497e0beffbbe60e34bfe624fc076b206e72ca2d59cbf746f1305c5d",
    "p003/rainbow_02_whisper.wav":
        "642fb5894dcd02871f9abe55f3ed147ef8f6b9371941ef513287351859f7ff29",
    "p003/nonverbal_laughter_open.wav":
        "9426c3f4c8290f3264179ffc6b995139ec7eefb53dca226df7ac361460df3d9d",
    "p004/rainbow_01_regular.wav":
        "5e7ddb77c8eb83b9375bd1eac154030798146761904710df7547b507f1140776",
    "p004/rainbow_02_whisper.wav":
        "1cee934336002f15d6cd3b33326b63be94b04ed118bdb3f9b372ddfd098f4629",
    "p004/nonverbal_laughter_open.wav":
        "3239697d33406056e97d65c493c23d58ef40e1d215809f42887c915191c0d8ec",
}

# Each of these recordings is in the public domain (CC0), from ESC-50.
NOISE_SUMS = {
    "1-79711-A-32.wav":
        "f3fd05d3bfed74942257ef036a83c7775c00a4213fd471c5ad6868e9487db525",
    "3-155570-A-32.wav":
        "d9a50c67926f09ea4f9b1530182634ebf958f4cb17508ab1c2d3e89d93a73b37",
    "3-159348-A-36.wav":
        "5e2a850746457f0823b26ae31227d340b3dafab392e1b5714bbc63502be6cdc0",
    "2-141681-A-36.wav":
        "026fec8e7c4352de859263c9ddd2e1550b43c88508c34df8fb5b36ece4f11c1c",
    "2-118072-A-0.wav":
        "c2003f5ce159e77c3a0e52ff042567d159ea8eab6cd3081e64c0b709556dcb4e",
    "2-122104-A-0.wav":
        "0ed7ff66a9d9a570768815d0027803283f091201ec8bf742f466441ad051f736",
}
NOISE_KINDS = {
    "keyboard": ("1-79711-A-32.wav", "3-155570-A-32.wav"),
    "vacuum cleaner": ("3-159348-A-36.wav", "2-141681-A-36.wav"),
    "dog": ("2-118072-A-0.wav", "2-122104-A-0.wav"),
}


def pinned(name, sha256, load):
    path = CACHE / f"{sha256[:12]}-{name}"
    data = path.read_bytes() if path.exists() else load()
    found = hashlib.sha256(data).hexdigest()
    if found != sha256:
        raise ValueError(f"{name} has checksum {found}, expected {sha256}")
    if not path.exists():
        CACHE.mkdir(parents=True, exist_ok=True)
        partial = path.with_suffix(f".{os.getpid()}")
        partial.write_bytes(data)
        partial.rename(path)
    return path


def download(url, first=None, last=None):
    headers = {} if first is None else {"Range": f"bytes={first}-{last - 1}"}
    with urllib.request.urlopen(urllib.request.Request(url, headers=headers), timeout=60) as reply:
        if first is not None and reply.status != 206:
            raise ValueError(f"{url} did not send the part that was asked for")
        return reply.read()


class _Parts(io.RawIOBase):
    """A file that is read piece by piece from somewhere else."""

    def __init__(self, size, part):
        self.size, self.part, self.at = size, part, 0

    def readable(self):
        return True

    def seekable(self):
        return True

    def seek(self, offset, whence=io.SEEK_SET):
        self.at = offset + {io.SEEK_SET: 0, io.SEEK_CUR: self.at, io.SEEK_END: self.size}[whence]
        return self.at

    def readinto(self, buffer):
        last = min(self.size, self.at + len(buffer))
        if last <= self.at:
            return 0
        data = self.part(self.at, last)
        buffer[: len(data)] = data
        self.at += len(data)
        return len(data)


def member(size, part, name):
    """One file from a zip, reading only the parts of the zip that it needs."""
    with zipfile.ZipFile(io.BufferedReader(_Parts(size, part), 1 << 18)) as archive:
        return archive.read(name)


def _from_archive(url, name):
    with urllib.request.urlopen(urllib.request.Request(url, method="HEAD"), timeout=60) as reply:
        size = int(reply.headers["Content-Length"])
    return member(size, lambda first, last: download(url, first, last), name)


def _samples(path):
    rate, data = wavfile.read(path)
    if data.dtype == np.int16:
        data = data / 32768
    return resample_poly(data.astype(np.float64), RATE, rate) if rate != RATE else data


def without_rumble(sound):
    """Drop what lies below 100 Hz.

    Some recordings hold more room rumble than whisper. Every suppressor removes it,
    which would count as losing the voice.
    """
    return sosfiltfilt(butter(4, 100, "highpass", fs=RATE, output="sos"), sound)


def voice(speaker, style):
    name = f"{speaker}/{style}.wav"
    return without_rumble(_samples(pinned(
        name.replace("/", "-"), VOICE_SUMS[name],
        lambda: _from_archive(f"{VOICES}{speaker}.zip", name),
    )))


def noise(name):
    return _samples(pinned(name, NOISE_SUMS[name], lambda: download(NOISES + name)))


def level(sound):
    """Average level of the sounding frames in dBFS, so that pauses do not count."""
    frames = sound[: len(sound) // FRAME * FRAME].reshape(-1, FRAME)
    energy = np.mean(frames**2, axis=1)
    return float(10 * np.log10(energy[energy > energy.max() / 1000].mean()))


def at_level(sound, dbfs):
    return sound * 10 ** ((dbfs - level(sound)) / 20)


def mix(voice, noise, snr_db):
    """The voice with noise that is this far below it whenever both can be heard."""
    return voice + np.resize(at_level(noise, level(voice) - snr_db), len(voice))
