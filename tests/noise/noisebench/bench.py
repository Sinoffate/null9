"""Compares noise suppressors by delay, noise removed, voice kept and processor use."""

import argparse
import itertools
import multiprocessing
import os
from concurrent.futures import ProcessPoolExecutor
from dataclasses import dataclass
from pathlib import Path

import numpy as np
from scipy.io import wavfile

from noisebench import engines, report, scores, sounds

LEAD_SECONDS = 1.0  # Lets each suppressor hear the noise before anyone speaks.
VOICE_SECONDS = 9.0
SNRS = (15, 5)
CLEAN = {
    # Style of the recording, and how loud it reaches the microphone in dBFS.
    "speech": ("rainbow_01_regular", -26),
    "whisper": ("rainbow_02_whisper", -36),
    "laughter": ("nonverbal_laughter_open", -26),
}
LISTENERS = (
    "https://raw.githubusercontent.com/microsoft/DNS-Challenge/"
    "785ab12275d5cf9341c5e946b0eee9f8825ece3b/DNSMOS/DNSMOS/sig_bak_ovr.onnx",
    "269fbebdb513aa23cddfbb593542ecc540284a91849ac50516870e1ac78f6edd",
)


@dataclass(frozen=True)
class Case:
    speaker: str
    style: str
    noise: str = ""
    file: str = ""
    snr: int = 0

    def voice(self):
        style, level = CLEAN[self.style]
        voice = sounds.at_level(sounds.voice(self.speaker, style), level)
        return np.concatenate(
            [np.zeros(int(LEAD_SECONDS * sounds.RATE)), voice[: int(VOICE_SECONDS * sounds.RATE)]]
        )

    def mixed(self):
        voice = self.voice()
        return sounds.mix(voice, sounds.noise(self.file), self.snr) if self.file else voice

    def name(self):
        return "-".join(filter(None, (
            self.speaker, self.style, self.noise.replace(" ", "-"),
            Path(self.file).stem, f"{self.snr}dB" if self.file else "",
        )))


def cases():
    clean = [Case(s, style) for style in CLEAN for s in sounds.SPEAKERS]
    noisy = [
        Case(s, "speech", kind, file, snr)
        for kind, files in sounds.NOISE_KINDS.items()
        for file, s, snr in itertools.product(files, sounds.SPEAKERS, SNRS)
    ]
    return clean, noisy


def clean_up(engine, group):
    return [heard for heard, _ in engines.ENGINES[engine]([case.mixed() for case in group])]


def after_lead(*sounds_with_lead):
    """The part to score. The lead would otherwise outweigh the short pauses in speech."""
    return [sound[int(LEAD_SECONDS * sounds.RATE):] for sound in sounds_with_lead]


def judge(case, heard, delay):
    """All scores for one sound."""
    voice, mixed, heard = after_lead(case.voice(), case.mixed(), scores.undo_delay(heard, delay))
    if not case.file:
        found = {"lost": scores.voice_lost(voice, heard)}
        if case.style == "speech":
            from visqol import VisqolApi

            likeness = VisqolApi()
            likeness.create(mode="audio")
            found["likeness"] = float(
                likeness.measure_from_arrays(voice, heard, sounds.RATE).moslqo
            )
        return found
    import onnxruntime

    options = onnxruntime.SessionOptions()
    options.intra_op_num_threads = 1
    listeners = onnxruntime.InferenceSession(engines.fetched(LISTENERS), options)
    spoken, background, overall = scores.listener_scores(listeners, heard)
    return {
        "removed": scores.noise_removed_db(voice, mixed, heard),
        "voice": spoken, "background": background, "overall": overall,
    }


def processor_share(engine):
    """Part of one core that the engine needs: the fastest of three runs, with nothing else."""
    voice = Case("p004", "speech", "keyboard", "1-79711-A-32.wav", 15).mixed()
    seconds = min(took for _, took in engines.ENGINES[engine]([voice] * 3))
    return seconds / (len(voice) / sounds.RATE)


def average(found, key, wanted=lambda case: True):
    return float(np.mean([s[key] for case, s in found.items() if key in s and wanted(case)]))


def rows(name, delay, share, found):
    summary = [name, f"{delay * 1000 / sounds.RATE:.0f} ms", f"{share:.1%}"]
    removed = [f"{average(found, 'removed', lambda c, k=k: c.noise == k):.0f} dB"
               for k in sounds.NOISE_KINDS]
    panel = [f"{average(found, key, lambda c, s=s: c.snr == s):.2f}"
             for s in SNRS for key in ("voice", "background", "overall")]
    kept = [f"{average(found, 'likeness'):.2f}"]
    kept += [f"{average(found, 'lost', lambda c, k=k: c.style == k):.0%}" for k in CLEAN]
    return summary + removed, [name, *panel], [name, *kept]


def main():
    parser = argparse.ArgumentParser(prog="noisebench", description=__doc__)
    parser.add_argument("--only", nargs="+", choices=engines.ENGINES, metavar="ENGINE",
                        default=list(engines.ENGINES), help=", ".join(engines.ENGINES))
    parser.add_argument("--save", type=Path, metavar="FOLDER", help="keep the sounds to listen to")
    options = parser.parse_args()

    clean, noisy = cases()
    everything = clean + noisy
    for case in everything:  # Fetch before the workers start, so that they do not race.
        case.mixed()
    engines.fetched(LISTENERS)
    shares = {engine: processor_share(engine) for engine in options.only}

    context = multiprocessing.get_context("spawn")
    workers = os.cpu_count()
    with ProcessPoolExecutor(workers, mp_context=context) as pool:
        groups = [everything[at::workers] for at in range(workers)]
        waiting = {e: [pool.submit(clean_up, e, g) for g in groups] for e in options.only}
        tables = ([], [], [])
        for engine, jobs in waiting.items():
            heard = {c: h for g, job in zip(groups, jobs) for c, h in zip(g, job.result())}
            delay = int(np.median([
                scores.delay_samples(c.voice(), heard[c]) for c in clean if c.style == "speech"
            ]))
            if options.save:
                keep(options.save / engine.replace(" ", "-"), heard, delay)
            judged = {c: pool.submit(judge, c, h, delay) for c, h in heard.items()}
            found = {c: job.result() for c, job in judged.items()}
            for table, row in zip(tables, rows(engine, delay, shares[engine], found)):
                table.append(row)

    kinds = [f"{kind} removed" for kind in sounds.NOISE_KINDS]
    panel = [f"{what}, {snr} dB" for snr in SNRS for what in ("voice", "background", "overall")]
    kept = ["clean speech", *(f"{style} lost" for style in CLEAN)]
    print("\n\n".join([
        report.table(["Engine", "Delay", "One core", *kinds], tables[0]),
        report.table(["Engine", *panel], tables[1]),
        report.table(["Engine", *kept], tables[2]),
    ]))


def keep(folder, heard, delay):
    folder.mkdir(parents=True, exist_ok=True)
    for case, sound in heard.items():
        wavfile.write(folder / f"{case.name()}.wav", sounds.RATE,
                      engines.to_int16(scores.undo_delay(sound, delay)))
