"""The sounds that are played into a call, and how good they are afterwards."""

import subprocess
import tempfile
import warnings
from dataclasses import dataclass, replace
from pathlib import Path

import numpy as np
from scipy.io import wavfile
from visqol import VisqolApi

from callbench import downloads

RATE = 48000
GAP_SECONDS = 1.0
CLIP_SECONDS = 8.0
ROOM_NOISE = 0.001  # Loudness of a quiet room through a headset, about -60 dB.
# ViSQOL's own Apache 2.0 test files, so nothing here needs its own licence.
SOURCE = (
    "https://raw.githubusercontent.com/google/visqol/"
    "a1598b143e73441b19d7ca054f55cd8f920565bf/testdata/"
)


@dataclass(frozen=True)
class Clip:
    name: str
    path: str
    sha256: str
    repeat: int = 1
    music: bool = False
    pause_seconds: float = 0  # Quiet after each repeat.

    def samples(self):
        """Stereo samples from -1 to 1."""
        path = downloads.fetch(SOURCE + self.path, self.sha256)
        with warnings.catch_warnings():  # The files also hold editing notes.
            warnings.simplefilter("ignore", wavfile.WavFileWarning)
            rate, data = wavfile.read(path)
        if rate != RATE or data.dtype != np.int16:
            raise ValueError(f"{self.path} must be 16-bit sound at {RATE} Hz")
        sound = data.astype(np.float64) / 32768
        if sound.ndim == 1:
            sound = np.column_stack([sound, sound])
        if self.pause_seconds:
            return np.tile(with_pauses(sound, self.pause_seconds), (self.repeat, 1))
        return np.tile(sound, (self.repeat, 1))[: int(CLIP_SECONDS * RATE)]


def with_pauses(sound, seconds):
    """Add a pause. A real pause has faint noise, which is harder to spot than silence."""
    padded = np.concatenate([sound, np.zeros((int(seconds * RATE), 2))])
    noise = np.random.default_rng(1).normal(0, ROOM_NOISE, len(padded))
    return padded + noise[:, None]


CLIPS = [
    Clip(
        "speech", "clean_speech/CA01_01.wav",
        "9d150f092cd14a98c2ae2ff8ca8e5bc9445e245a95db5074ca75103bad61ae16", repeat=3,
    ),
    Clip(
        "band", "conformance_testdata_subset/steely48_stereo.wav",
        "4ea466e5ee48224d78502799b9547ee4fbab1e3b8552757b3f1019017676b67a",
        music=True,
    ),
    Clip(
        "castanets", "conformance_testdata_subset/castanets48_stereo.wav",
        "9d47aac38d9ccca511be0419222a0bf6125b411f8b4600c6a289fbcd78bd0cb7",
        music=True,
    ),
]


def words(sound, seconds, repeat):
    """Cut out the pauses. The faint noise in them would drown out changes to the words."""
    if not seconds:
        return sound
    pause = int(seconds * RATE)
    return np.concatenate([part[:-pause] for part in np.split(sound, repeat)])


# The speech clip again, for judging what happens around pauses.
PAUSES = replace(CLIPS[0], name="pauses", pause_seconds=2)


def playlist(clips):
    """Join clips with silence between them. Returns the sound and where each starts."""
    silence = np.zeros((int(GAP_SECONDS * RATE), 2))
    parts, starts, position = [], {}, 0
    for name, clip in clips.items():
        starts[name] = position
        parts += [clip, silence]
        position += len(clip) + len(silence)
    return np.concatenate(parts), starts


def opus_alone(sound, profile):
    """The sound after Opus at the same settings, with no call in between."""
    with tempfile.TemporaryDirectory(prefix="null9-media-") as folder:
        original, coded, decoded = (Path(folder, n) for n in ("a.wav", "b.opus", "c.wav"))
        wavfile.write(original, RATE, sound.astype(np.float32))
        run = ["ffmpeg", "-v", "error", "-i"]
        subprocess.run(
            [*run, original, "-c:a", "libopus", "-b:a", str(profile.bitrate),
             "-ac", str(profile.channels), "-vbr", "off" if profile.constant else "on",
             "-application", "voip" if profile.channels == 1 else "audio",
             "-frame_duration", str(profile.frame_ms), coded],
            check=True,
        )
        subprocess.run(
            [*run, coded, "-ac", "1", "-ar", str(RATE), "-c:a", "pcm_f32le", decoded], check=True
        )
        return wavfile.read(decoded)[1].astype(np.float64)


def score(original, heard):
    """ViSQOL's opinion of the sound, from 1 (bad) to about 4.7 (no difference)."""
    if not np.any(heard):
        return 1.0
    judge = VisqolApi()
    judge.create(mode="audio")
    return float(judge.measure_from_arrays(original.mean(axis=1), heard, RATE).moslqo)
