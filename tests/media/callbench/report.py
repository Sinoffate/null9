"""Compares results with the targets in docs/plans/step-2-voice-proof.md."""

DELAY_TARGET_MS = {"median": 120, "p95": 150}
QUALITY_DROP_TARGET = {False: 0.2, True: 0.5}  # The key says if packets were lost.
GAP_TARGET_MS = 100
JUDGED_CLIP = "speech"


def leg_loss(loss):
    """Loss for each of two legs in a row that together lose `loss`."""
    return 1 - (1 - loss) ** 0.5


def misses(result):
    found = []
    delay = result["delay_ms"]
    if delay is None:
        found.append("no delay could be measured")
    elif not result["loss"]:
        for name, target in DELAY_TARGET_MS.items():
            if delay[name] > target:
                found.append(f"delay {name} {delay[name]:.0f} ms is over {target} ms")
    clip = result["clips"][JUDGED_CLIP]
    drop = clip["alone"] - clip["call"]
    allowed = QUALITY_DROP_TARGET[result["loss"] > 0]
    if drop > allowed:
        found.append(f"quality is {drop:.2f} below Opus alone, over {allowed}")
    if clip["gap_ms"] is None:
        found.append("speech was not heard")
    elif clip["gap_ms"] > GAP_TARGET_MS:
        found.append(f"a gap of {clip['gap_ms']:.0f} ms is over {GAP_TARGET_MS} ms")
    return found


def lines(name, result):
    delay = result["delay_ms"]
    yield f"{name}"
    if delay:
        yield (
            f"  Delay: median {delay['median']:.0f} ms, 95% {delay['p95']:.0f} ms, "
            f"longest {delay['max']:.0f} ms (the test itself adds {result['test_delay_ms']:.0f} ms)"
        )
    yield f"  {'Clip':<10} {'Opus alone':>10} {'Call':>6} {'Drop':>6} {'Longest gap':>12}"
    for clip, numbers in result["clips"].items():
        gap = "not heard" if numbers["gap_ms"] is None else f"{numbers['gap_ms']:.0f} ms"
        drop = numbers["alone"] - numbers["call"]
        yield (
            f"  {clip:<10} {numbers['alone']:>10.2f} {numbers['call']:>6.2f} "
            f"{drop:>6.2f} {gap:>12}"
        )
    missed = misses(result)
    yield "  Targets: met" if not missed else f"  Targets missed: {'; '.join(missed)}"
