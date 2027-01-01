"""Works out from what the two apps said how long something was gone."""

from bisect import bisect_right

# In milliseconds. Between words there are gaps nearly as long when nothing changes.
SHORT = 400
# Without a sound in the microphone, something arrives only every 400 ms.
SILENT = 600


def arrivals(said, what):
    """When more of `what` had arrived, in milliseconds. A new connection counts from 0 again."""
    times, before = [], 0
    for line in said:
        if what not in line:
            continue
        if line[what] and line[what] != before:
            times.append(line["t"])
        before = line[what]
    return times


def gaps(times, start, end, short=SHORT):
    """Every gap longer than `short` in that time, as its beginning and end."""
    first = bisect_right(times, start) - 1
    seen = times[max(first, 0):bisect_right(times, end)] + [end]
    if first < 0:
        seen.insert(0, start)
    return [(a, b) for a, b in zip(seen, seen[1:]) if b - a > short]


def value_at(said, what, when):
    """What an app had said last about `what` at that time."""
    value = None
    for line in said:
        if line["t"] > when:
            break
        value = line.get(what, value)
    return value


def first_after(said, what, when, wanted):
    """When `what` first was as wanted, from that time on. None if it never was."""
    if wanted(value_at(said, what, when)):
        return when
    return next(
        (line["t"] for line in said if line["t"] > when and what in line and wanted(line[what])),
        None,
    )


def share(values, part):
    """The value that this part of all values stay at or under."""
    ordered = sorted(values)
    return ordered[max(0, -(-len(ordered) * part // 100) - 1)]
