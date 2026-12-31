"""Turns runs into rows of a table."""

import statistics

RATE = 48000


def without_the_test(run):
    """The delay of one run, without what the test itself adds.

    The recorder hears its own sound one block later even without a call, and each round makes
    the network a little slower, so that the clocks of the two players meet at different points.
    """
    return run["delay_ms"] - run["block"] * 1000 / RATE - run["offset_ms"]


def row(runs):
    """The middle, the lowest and the highest delay of the runs, and their gaps for each minute."""
    delays = [without_the_test(run) for run in runs if run["delay_ms"] is not None]
    minutes = sum(run["seconds"] for run in runs) / 60
    scores = [run["score"] for run in runs if run.get("score")]
    return {
        "runs": len(runs),
        "delay_ms": statistics.median(delays) if delays else None,
        "lowest_ms": min(delays, default=None),
        "highest_ms": max(delays, default=None),
        "gaps_per_minute": sum(run["gaps"] for run in runs) / minutes,
        "filled_in_percent": 100 * sum(run["filled_ms"] for run in runs) / (minutes * 60000),
        "skipped": sum(run["skipped"] for run in runs),
        "score": statistics.median(scores) if scores else None,
    }


def table(rows):
    lines = [
        "| Setting | Delay | From run to run | Gaps a minute | Sound filled in | Blocks the machine missed | Music score |",
        "| --- | --- | --- | --- | --- | --- | --- |",
    ]
    for name, r in rows.items():
        if r["delay_ms"] is None:
            delay = spread = "Not found"
        else:
            delay = f"{r['delay_ms']:.1f} ms"
            spread = f"{r['lowest_ms']:.1f} to {r['highest_ms']:.1f} ms"
        score = f"{r['score']:.2f}" if r["score"] else "Not judged"
        lines.append(
            f"| {name} | {delay} | {spread} | {r['gaps_per_minute']:.1f} | "
            f"{r['filled_in_percent']:.2f}% | {r['skipped']} | {score} |"
        )
    return "\n".join(lines)
