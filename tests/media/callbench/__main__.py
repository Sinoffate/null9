"""Holds test calls and prints delay and quality. Run with --help for options."""

import argparse
import asyncio
import json
import multiprocessing
import statistics
import sys
from concurrent.futures import ProcessPoolExecutor
from functools import partial

from callbench import analysis, call, report, server, sounds
from callbench.impair import Impairment

# Delay differs by up to about 15 ms from one call to the next, depending on how the
# two ends' audio blocks happen to line up, and lost packets hit each call
# differently. Many calls give a steady middle value.
ROUNDS = 2
CALLS_PER_ROUND = 12
# Without loss every call sounds the same, so there is no need to score them all.
SCORED_WITHOUT_LOSS = 4


def arguments():
    parser = argparse.ArgumentParser(prog="callbench", description=__doc__)
    parser.add_argument("--loss", type=float, nargs="+", default=[0, 5], metavar="PERCENT",
                        help="packets lost between talker and listener, one set of calls for each")
    parser.add_argument("--burst", type=float, default=1, help="average packets lost in a row")
    parser.add_argument("--rtt", type=float, default=30, metavar="MS",
                        help="round trip between each person and the server")
    parser.add_argument("--jitter", type=float, default=0, metavar="MS",
                        help="most extra delay on each packet, each way")
    parser.add_argument("--kbps", type=int, default=96)
    parser.add_argument("--stereo", action="store_true")
    parser.add_argument("--constant", action="store_true", help="constant bitrate")
    parser.add_argument("--frame", type=int, choices=[10, 20], default=20, metavar="MS",
                        help="sound in each packet, 10 or 20 ms")
    parser.add_argument("--music", action="store_true", help="also play music, which takes longer")
    parser.add_argument("--dtx", action="store_true",
                        help="silence detection: send almost nothing during pauses")
    parser.add_argument("--pauses", action="store_true", help="also play speech with pauses")
    parser.add_argument("--no-encryption", action="store_true")
    parser.add_argument("--seed", type=int, default=1, help="picks which packets are lost")
    parser.add_argument("--json", action="store_true")
    return parser.parse_args()


async def hold_calls(options, profile, sound):
    keys = server.Keys.random()
    heard = {}
    async with server.running(keys):
        for percent in options.loss:
            impairment = Impairment(
                delay_ms=options.rtt / 2, jitter_ms=options.jitter,
                loss=report.leg_loss(percent / 100), burst=options.burst, seed=options.seed,
            )
            heard[percent] = [
                one
                for _ in range(ROUNDS)
                for one in await call.hold(
                    keys, sound, profile, impairment, calls=CALLS_PER_ROUND,
                    encrypted=not options.no_encryption,
                )
            ]
    return heard


def run(options):
    profile = call.Profile(
        bitrate=options.kbps * 1000,
        channels=2 if options.stereo else 1,
        constant=options.constant,
        frame_ms=options.frame,
        silence_detection=options.dtx,
    )
    chosen = [clip for clip in sounds.CLIPS if options.music or not clip.music]
    if options.pauses:
        chosen.append(sounds.PAUSES)
    clips = {clip.name: clip.samples() for clip in chosen}
    words = {
        clip.name: partial(sounds.words, seconds=clip.pause_seconds, repeat=clip.repeat)
        for clip in chosen
    }
    sound, starts = sounds.playlist(clips)
    heard = asyncio.run(hold_calls(options, profile, sound))

    # Scoring is heavy, so it waits until no call is running that it could disturb.
    # Workers start fresh, because copying a process that has threads can hang it.
    with ProcessPoolExecutor(mp_context=multiprocessing.get_context("spawn")) as pool:
        alone = {
            name: pool.submit(
                sounds.score, words[name](clip),
                words[name](sounds.opus_alone(clip, profile)[: len(clip)]),
            )
            for name, clip in clips.items()
        }
        waiting = {
            percent: measure(
                pool, calls, clips, words, starts, len(calls) if percent else SCORED_WITHOUT_LOSS
            )
            for percent, calls in heard.items()
        }
        return {
            f"{percent:g}% loss": {
                "loss": percent / 100,
                "delay_ms": delays,
                "test_delay_ms": statistics.median(c.test_delay_ms for c in heard[percent]),
                "clips": {
                    name: {
                        "alone": alone[name].result(),
                        "call": statistics.mean(score.result() for score in scores),
                        "gap_ms": gap,
                    }
                    for name, (scores, gap) in measured.items()
                },
                "stats": [c.stats for c in heard[percent]],
            }
            for percent, (delays, measured) in waiting.items()
        }


def measure(pool, calls, clips, words, starts, scored):
    """Delay over all calls, and for each clip its pending scores and longest gap."""
    every_delay = []
    measured = {name: ([], []) for name in clips}
    for number, heard in enumerate(calls):
        sent, received = heard.sent, heard.received
        delays = analysis.delays_ms(sent, received, sounds.RATE)
        every_delay += delays
        late = int(statistics.median(delays or [0]) * sounds.RATE / 1000)
        for name, clip in clips.items():
            start, (scores, gaps) = starts[name], measured[name]
            part = slice(start, start + len(clip) + sounds.RATE // 2)
            gaps.append(analysis.longest_gap_ms(sent[part], received[part], sounds.RATE))
            if number < scored:
                piece = received[start + late :][: len(clip)]
                scores.append(pool.submit(sounds.score, words[name](clip), words[name](piece)))
    return analysis.summary(every_delay), {
        name: (scores, None if None in gaps else max(gaps))
        for name, (scores, gaps) in measured.items()
    }


def main():
    options = arguments()
    results = run(options)
    if options.json:
        print(json.dumps(results, indent=2))
    else:
        for name, result in results.items():
            print("\n".join(report.lines(name, result)))
    return 1 if any(report.misses(result) for result in results.values()) else 0


if __name__ == "__main__":
    sys.exit(main())
