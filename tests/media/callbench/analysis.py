"""Turns recordings and counters into numbers."""

import numpy as np
from scipy.signal import correlate

WINDOW_SECONDS = 1.0
LONGEST_DELAY_SECONDS = 1.0
SILENCE_RMS = 1e-3
LEAST_MATCH = 0.4
GAP_FRAME_SECONDS = 0.01
GAP_SLACK_FRAMES = 3  # Lets the delay drift by 30 ms without calling it a gap.
AUDIBLE_RMS = 1e-2


def delays_ms(sent, received, rate):
    """Delay of the received sound behind the sent sound, for each second with sound.

    Both arrays must be mono and recorded on the same clock.
    """
    return [delay for delay in _delay_by_second(sent, received, rate) if delay is not None]


def _delay_by_second(sent, received, rate):
    window = int(WINDOW_SECONDS * rate)
    longest = int(LONGEST_DELAY_SECONDS * rate)
    found = []
    for start in range(0, len(sent) - window + 1, window):
        piece = sent[start : start + window]
        if np.sqrt(np.mean(piece**2)) < SILENCE_RMS:
            found.append(None)
            continue
        later = received[start : start + window + longest]
        if len(later) < window:
            break
        match = correlate(later, piece, mode="valid", method="fft")
        squares = np.concatenate([[0.0], np.cumsum(later**2)])
        energy = squares[window:] - squares[:-window]
        match = match / np.sqrt(np.maximum(energy, 1e-9) * np.sum(piece**2))
        best = int(np.argmax(match))
        found.append(best * 1000 / rate if match[best] >= LEAST_MATCH else None)
    return found


def summary(values):
    if not len(values):
        return None
    ordered = np.asarray(values, dtype=float)
    return {
        "median": float(np.median(ordered)),
        "p95": float(np.percentile(ordered, 95, method="inverted_cdf")),
        "max": float(ordered.max()),
    }


def longest_gap_ms(sent, received, rate):
    """Longest stretch in which sound was sent but almost none was heard."""
    delays = _delay_by_second(sent, received, rate)
    if all(delay is None for delay in delays):
        return None
    size = int(GAP_FRAME_SECONDS * rate)
    before, after = _loudness(sent, size), _loudness(received, size)
    frames_per_second = round(1 / GAP_FRAME_SECONDS)
    typical = float(np.median([delay for delay in delays if delay is not None]))
    longest = run = 0
    for frame in np.flatnonzero(before > AUDIBLE_RMS):
        # A pause in the original is skipped, so it neither starts nor ends a gap.
        # The delay can change at any moment, so accept every delay seen nearby.
        second = frame // frames_per_second
        near = [d for d in delays[max(0, second - 1) : second + 2] if d is not None]
        near = [delay / 1000 * frames_per_second for delay in near or [typical]]
        first = max(0, frame + int(min(near)) - GAP_SLACK_FRAMES)
        last = frame + int(max(near)) + GAP_SLACK_FRAMES + 1
        if last > len(after):
            break
        run = run + 1 if after[first:last].max() < 0.1 * before[frame] else 0
        longest = max(longest, run)
    if not longest:
        return 0
    return (longest + 2 * GAP_SLACK_FRAMES) * size * 1000 / rate


def _loudness(sound, size):
    frames = sound[: len(sound) // size * size].reshape(-1, size)
    return np.sqrt(np.mean(frames**2, axis=1))
