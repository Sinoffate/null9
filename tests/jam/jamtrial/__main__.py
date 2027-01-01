"""python -m jamtrial engine | own | long | networks | sound"""

import argparse
import asyncio
import json
import time
from pathlib import Path

import numpy as np

from callbench import sounds
from jamtrial import browser, own, report, sound
from jamtrial.network import Network

# Added to the network's delay, one for each round. See report.without_the_test.
OFFSETS_MS = (0, 0.9, 1.8)

ENGINE = {
    "As calls are today": browser.Settings(),
    "10 ms packets": browser.Settings(frame_ms=10),
    "Direct connection": browser.Settings(direct=True),
    "No waiting for late packets": browser.Settings(no_waiting=True),
    "Smallest sound buffers": browser.Settings(small_buffers=True),
    "No echo or noise removal": browser.Settings(cleaning=False),
    "All of it": browser.Settings(10, True, True, True, False),
}
CHOSEN_BLOCK, CHOSEN = 128, own.Path()


def music():
    clips = {clip.name: clip.samples() for clip in sounds.CLIPS}
    joined, starts = sounds.playlist(clips)
    return clips, joined, starts


def music_score(clips, starts, heard, delay):
    """ViSQOL's opinion of the two pieces of music. The speech is only there to find the delay."""
    lead = int((sound.LEAD_SECONDS + delay / 1000) * sound.RATE)
    found = []
    for clip in sounds.CLIPS:
        if clip.music:
            begin = lead + starts[clip.name]
            found.append(sounds.score(clips[clip.name], heard[begin : begin + len(clips[clip.name])].mean(axis=1)))
    return float(np.mean(found))


def one(sent, heard, block, offset, **counts):
    delay = sound.delay_ms(sent, heard)
    return {"delay_ms": delay and delay["median"], "slowest_ms": delay and delay["max"],
            "block": block, "offset_ms": offset, "seconds": len(sent) / sound.RATE, **counts}


def engine_run(settings, net, offset):
    clips, joined, starts = music()
    # The calls of today go through a server at one person's home or at a third one. That is the
    # way to a home twice.
    net = Network(net.ms + offset / (1 if settings.direct else 2), net.jitter_ms, net.loss, net.seed)
    with sound.system(browser.SMALL_BLOCK if settings.small_buffers else None) as env:
        sent, heard, info = asyncio.run(browser.measure(env, settings, net, joined))
    more = {key: info["after"][key] - info["before"][key] for key in (
        "concealmentEvents", "concealedSamples", "jitterBufferDelay", "jitterBufferEmittedCount")}
    run = one(sent, heard, info["block"], offset, gaps=more["concealmentEvents"],
              filled_ms=more["concealedSamples"] * 1000 / sound.RATE,
              waited_ms=1000 * more["jitterBufferDelay"] / more["jitterBufferEmittedCount"],
              skipped=info["skipped"])
    if run["delay_ms"]:
        run["score"] = music_score(clips, starts, heard, run["delay_ms"])
    return run


def own_run(block, path, net, offset, minutes=None, judged=False):
    clips, joined, starts = music()
    net = Network(net.ms + offset, net.jitter_ms, net.loss, net.seed)
    with sound.system(block) as env, own.call(env, path, net) as (counts, ending):
        time.sleep(3)
        before, began = counts(), time.monotonic()
        sent, heard, info = sound.through(env, joined)
        if minutes:
            time.sleep(max(0, minutes * 60 - (time.monotonic() - began)))
        after, seconds = counts(), time.monotonic() - began
    more = {key: after[key] - before[key] for key in after}
    if more["refused"] or ending["smallest"] != ending["largest"]:
        raise RuntimeError(f"The sound was not sealed or not of one size: {more} {ending}")
    run = one(sent, heard, info["block"], offset, gaps=more["gaps"],
              filled_ms=more["missing"] * path.frame * 1000 / sound.RATE,
              skipped=more["skipped"] + ending["skipped"] + info["skipped"],
              kbits=ending["network"]["bytes"] * 8 / 1000 / (seconds + 3))  # It ran for 3 seconds before.
    run["seconds"] = seconds
    if judged and run["delay_ms"]:
        run["score"] = music_score(clips, starts, heard, run["delay_ms"])
    return run


def plan(what):
    """The rows of a table, each with a function that does one run."""
    good = Network()
    if what == "engine":
        return {name: lambda o, s=s: engine_run(s, good, o) for name, s in ENGINE.items()}
    if what == "own":
        return {
            f"Blocks of {block}, waits {ms} ms": lambda o, b=block, ms=ms: own_run(b, own.Path(wait=ms * 48), good, o)
            for block, waits in ((64, (2, 3, 5)), (128, (1, 2, 3, 4, 5))) for ms in waits
        }
    if what == "long":
        return {"Ten minutes": lambda o: own_run(CHOSEN_BLOCK, CHOSEN, good, o, minutes=10)}
    if what == "networks":
        nets = {
            "Up to 5 ms late": Network(jitter_ms=5), "Up to 10 ms late": Network(jitter_ms=10),
            "1% lost": Network(loss=0.01),
        }
        return {
            f"{name}, waits {ms} ms": lambda o, n=net, ms=ms: own_run(CHOSEN_BLOCK, own.Path(wait=ms * 48), n, o)
            for name, net in nets.items() for ms in (5, 8, 13)
        }
    return {
        f"{frame / 48:g} ms packets, {kbits} kbit/s":
            lambda o, f=frame, k=kbits: own_run(CHOSEN_BLOCK, own.Path(f, 480, k), good, o, judged=True)
        for frame, kbits in ((120, 128), (120, 256), (240, 128), (240, 256), (480, 128))
    }


def main():
    parser = argparse.ArgumentParser(prog="jamtrial", description=__doc__)
    parser.add_argument("what", choices=["engine", "own", "long", "networks", "sound"])
    parser.add_argument("--rounds", type=int, default=3, choices=[1, 2, 3])
    parser.add_argument("--out", type=Path, help="write every run to this file")
    given = parser.parse_args()
    rows = plan(given.what)
    runs = {name: [] for name in rows}
    # Round after round, so that a busy minute of the machine does not hit one row only.
    for offset in OFFSETS_MS[: given.rounds]:
        for name, run in rows.items():
            runs[name].append(run(offset))
            print(name, json.dumps(runs[name][-1]), flush=True)
            if given.out:
                given.out.write_text(json.dumps(runs, indent=1), encoding="utf-8")
    print("\n" + report.table({name: report.row(found) for name, found in runs.items()}))


if __name__ == "__main__":
    main()
