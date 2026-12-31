"""Makes the sounds of the trial from the clips that tests/media uses."""

import sys
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "media"))
from callbench import sounds

RATE = 48000


def level(sound):
    return 10 * np.log10(np.mean(sound**2) + 1e-12)


def at_level(sound, decibels):
    return sound * 10 ** ((decibels - level(sound)) / 20)


def write(path, sound):
    np.round(np.clip(sound, -1, 1) * 32767).astype(np.int16).tofile(path)


def make(folder):
    folder.mkdir(parents=True, exist_ok=True)
    clips = {clip.name: clip.samples() for clip in sounds.CLIPS}
    quiet = np.zeros((RATE // 2, 2))
    # Music and hits, as in a game or a film.
    write(
        folder / "stream.raw",
        np.concatenate([
            at_level(clips["band"], -20), quiet, at_level(clips["castanets"], -24), quiet,
        ]),
    )
    speech = clips["speech"]
    write(folder / "person.raw", at_level(speech, -26).mean(axis=1))
    # Another voice, for the one on the headset: the same words, lower and later.
    places = np.arange(0, len(speech) - 1, 0.82)
    other = np.column_stack([np.interp(places, np.arange(len(speech)), c) for c in speech.T])
    write(folder / "voice.raw", at_level(np.roll(other, RATE * 3, axis=0), -23))
    # For the hour: a quiet tone to notice gaps by, and a beep of 200 ms every 5 seconds.
    t = np.arange(RATE * 5) / RATE
    beep = 0.02 * np.sin(2 * np.pi * 300 * t) + 0.4 * np.sin(2 * np.pi * 2000 * t) * (t < 0.2)
    write(folder / "beeps.raw", np.column_stack([beep, beep]))


if __name__ == "__main__":
    make(Path(sys.argv[1]))
