"""Turns a cleaned-up recording into numbers."""

import numpy as np
from scipy.signal import correlate, resample_poly

RATE = 48000
FRAME = RATE // 100
LONGEST_DELAY = RATE // 5
# A frame of the clean voice is sound above -25 dB of its loudest frame, and a pause
# below -45 dB. What lies between is the tail of a word and counts as neither.
SOUND_DB, PAUSE_DB = -25, -45
MOST_REMOVED_DB = 80
LOST_DB = -10

LISTENER_RATE = 16000
LISTENER_WINDOW = 144160


def delay_samples(sent, heard):
    match = correlate(heard, sent, mode="full", method="fft")[len(sent) - 1 :]
    return int(np.argmax(np.abs(match[:LONGEST_DELAY])))


def undo_delay(heard, delay):
    return np.concatenate([heard[delay:], np.zeros(delay)])


def _energy(sound):
    frames = sound[: len(sound) // FRAME * FRAME].reshape(-1, FRAME)
    return np.mean(frames**2, axis=1)


def _loudness_db(voice):
    energy = _energy(voice)
    return 10 * np.log10(np.maximum(energy, 1e-20) / energy.max())


def noise_removed_db(voice, mixed, heard):
    """How much quieter the noise became in the pauses of the clean voice."""
    pause = _loudness_db(voice) < PAUSE_DB
    before, after = _energy(mixed)[pause].sum(), _energy(heard)[pause].sum()
    if after <= before * 10 ** (-MOST_REMOVED_DB / 10):
        return MOST_REMOVED_DB
    return float(10 * np.log10(before / after))


def voice_lost(voice, heard):
    """Share of the voice's sounding frames that came out over 10 dB too quiet."""
    sounding = _loudness_db(voice) > SOUND_DB
    kept = _energy(heard)[sounding] / _energy(voice)[sounding]
    return float(np.mean(kept < 10 ** (LOST_DB / 10)))


def published_scale(voice, background, overall):
    """DNSMOS P.835's own curves from the model's raw output to a 1 to 5 score."""
    return (
        float(np.polyval([-0.08397278, 1.22083953, 0.0052439], voice)),
        float(np.polyval([-0.13166888, 1.60915514, -0.39604546], background)),
        float(np.polyval([-0.06766283, 1.11546468, 0.04602535], overall)),
    )


def listener_windows(sound):
    """The 9.01 second pieces, one second apart, that DNSMOS judges."""
    while len(sound) < LISTENER_WINDOW:
        sound = np.concatenate([sound, sound])
    last = len(sound) - LISTENER_WINDOW
    return [sound[at : at + LISTENER_WINDOW] for at in range(0, last + 1, LISTENER_RATE)]


def listener_scores(judge, heard):
    """What a panel would say of the voice, the background and the whole, from 1 to 5."""
    sound = resample_poly(heard, LISTENER_RATE, RATE).astype(np.float32)
    raw = [judge.run(None, {"input_1": w[np.newaxis]})[0][0] for w in listener_windows(sound)]
    return np.mean([published_scale(*r) for r in raw], axis=0)
