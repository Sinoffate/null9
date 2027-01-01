"""A made-up network between two homes, and the address changes that send a call through it."""

import contextlib
import json
import re
import subprocess
from dataclasses import dataclass

from jamtrial.sound import PROGRAM, real_time

RELAY = "127.0.0.2"


@dataclass(frozen=True)
class Network:
    ms: float = 15  # One way.
    jitter_ms: float = 2  # Up to this much on top, evenly spread.
    loss: float = 0
    seed: int = 1


@contextlib.contextmanager
def relay(listen, to, network):
    """Yields a dictionary that holds the counts once the relay has stopped."""
    process = subprocess.Popen(
        [*real_time(60), PROGRAM, "relay", listen, to, str(network.ms), str(network.jitter_ms),
         str(network.loss), str(network.seed)],
        stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True,
    )
    counts = {}
    try:
        if process.stdout.readline().strip() != "ready":
            raise RuntimeError("The relay did not start")
        yield counts
    finally:
        out, _ = process.communicate("\n", timeout=5)
        counts.update(json.loads(out))


CANDIDATE = re.compile(r"a=candidate:\S+ 1 udp \d+ (\S+) (\d+) typ host", re.IGNORECASE)


def own_address(sdp):
    """The first IPv4 address in a description, as ip:port."""
    for ip, port in CANDIDATE.findall(sdp):
        if ip.count(".") == 3:
            return f"{ip}:{port}"
    raise ValueError("No IPv4 address in the description")


def without_addresses(sdp):
    """So that this side can only answer to where packets come from, which is the relay."""
    return re.sub(r"a=(candidate:.*|end-of-candidates)\r?\n", "", sdp)


def only_address(sdp, address):
    ip, port = address.split(":")
    line = f"a=candidate:1 1 udp 2122260223 {ip} {port} typ host\r\n"
    bare = without_addresses(sdp)
    head, media = bare.split("m=", 1)
    first, rest = media.split("\n", 1)
    return f"{head}m={first}\n{line}{rest}"
