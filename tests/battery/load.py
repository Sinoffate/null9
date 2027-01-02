"""Reads how much work a phone has done, from what Android's kernel counts."""

import re
from collections import defaultdict

# One number for each thread is asked for with the others, so that they fit together. The phone
# does this itself, in one go: each question over adb wakes it up.
SCRIPT = """
echo "@uptime $(cat /proc/uptime)"
echo "@hz $(getconf CLK_TCK)"
echo "@cpu $(head -1 /proc/stat)"
echo "@switches $(grep ^ctxt /proc/stat)"
for p in /proc/[0-9]*; do echo "@process $(cat $p/stat)"; done 2> /dev/null
for t in /proc/$(pidof APP)/task/*; do
  echo "@thread $(cat $t/stat)"
  echo "@waits ${t##*/} $(grep ^voluntary $t/status)"
done 2> /dev/null
grep : /proc/net/dev | while read line; do echo "@network $line"; done
"""


def _stat(text):
    """The number, name and ticks of a process or thread. A name can hold spaces and brackets."""
    number, rest = text.split(" (", 1)
    name, rest = rest.rsplit(") ", 1)
    fields = rest.split()
    return int(number), name, int(fields[11]) + int(fields[12])


def read(text):
    """What the phone said, as numbers that only grow."""
    found = {"processes": {}, "threads": {}, "waits": {}, "network": {}}
    for line in text.splitlines():
        what, _, rest = line.strip().partition(" ")
        if what == "@uptime":
            found["seconds"] = float(rest.split()[0])
        elif what == "@hz":
            found["hz"] = int(rest)
        elif what == "@switches":
            found["switches"] = int(rest.split()[1])
        elif what in ("@process", "@thread") and ") " in rest:
            number, name, ticks = _stat(rest)
            found["processes" if what == "@process" else "threads"][number] = (name, ticks)
        elif what == "@waits" and len(rest.split()) == 3:
            number, _, count = rest.split()
            found["waits"][int(number)] = int(count)
        elif what == "@network":
            name, _, counts = rest.partition(":")
            counts = [int(one) for one in counts.split()]
            found["network"][name.strip()] = {
                "bytes in": counts[0], "packets in": counts[1],
                "bytes out": counts[8], "packets out": counts[9],
            }
    return found


def _kind(name):
    """Threads of one kind differ only in a number at the end, and that says nothing here."""
    return re.sub(r"[-_ #]*\d+$", "", name) or name


def _growth(before, after, hz, seconds):
    """Milliseconds of work in each second, by name. What began meanwhile counts from zero."""
    found = defaultdict(float)
    for number, (name, ticks) in after.items():
        old = before.get(number, (name, 0))
        # A number can have gone to another one meanwhile.
        grown = ticks - old[1] if old[1] <= ticks else ticks
        found[_kind(name)] += grown / hz * 1000 / seconds
    return dict(found)


def between(before, after, app):
    """What happened in each second between two readings. `app` is the number of its process."""
    seconds = after["seconds"] - before["seconds"]
    hz = after["hz"]
    processes = _growth(
        {n: p for n, p in before["processes"].items() if n != app},
        {n: p for n, p in after["processes"].items() if n != app}, hz, seconds)
    own = _growth({app: before["processes"][app]}, {app: after["processes"][app]}, hz, seconds)
    links = [name for name in after["network"] if name != "lo"]
    return {
        "app ms": sum(own.values()),
        "other ms": sum(processes.values()),
        "wakes": sum(count - before["waits"].get(number, 0)
                     for number, count in after["waits"].items()) / seconds,
        "switches": (after["switches"] - before["switches"]) / seconds,
        "threads": _growth(before["threads"], after["threads"], hz, seconds),
        "others": processes,
        **{what: sum(after["network"][link][what]
                     - before["network"].get(link, {}).get(what, 0) for link in links) / seconds
           for what in ("bytes in", "packets in", "bytes out", "packets out")},
    }
