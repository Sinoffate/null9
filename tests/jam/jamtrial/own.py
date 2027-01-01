"""The sound path of our own: Opus in short packets over a direct data channel."""

import contextlib
import json
import secrets
import subprocess
from dataclasses import dataclass

from jamtrial import network, sound


@dataclass(frozen=True)
class Path:
    frame: int = 120  # Samples in a packet. 120 are 2.5 ms.
    wait: int = 240  # Samples to wait for late packets, on top of one block.
    kbits: int = 256


@contextlib.contextmanager
def call(env, path, net, port=47000):
    """Yields a function that reads the listener's counts, and fills `report` at the end."""
    env = {**env, "JAM_KEY": secrets.token_hex(16)}
    report = {}
    with contextlib.ExitStack() as stack:
        def start(*words):
            process = subprocess.Popen(
                [*sound.real_time(50), *sound.with_jack(sound.PROGRAM, *map(str, words))],
                env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True,
            )
            stack.callback(process.wait)
            stack.callback(process.kill)
            return process

        talker = start("send", sound.MICROPHONE, path.frame, path.kbits)
        listener = start("hear", sound.SPEAKER, path.frame, path.wait)
        offer = _line(talker).replace("|", "\n")
        _say(listener, network.without_addresses(offer).replace("\n", "|"))
        answer = _line(listener).replace("|", "\n")
        listen = f"{network.RELAY}:{port}"
        with network.relay(listen, network.own_address(answer), net) as traffic:
            changed = network.only_address(answer.replace("\r", ""), listen).replace("\r", "")
            _say(talker, changed.replace("\n", "|"))
            if _line(talker) != "open" or _line(listener) != "open":
                raise RuntimeError("No connection")

            def counts():
                _say(listener, "counts")
                return json.loads(_line(listener))

            yield counts, report
            _say(talker, "stop")
            report.update(json.loads(_line(talker)))
        report["network"] = traffic


def _line(process):
    line = process.stdout.readline()
    if not line:
        raise RuntimeError("A player stopped")
    return line.strip()


def _say(process, text):
    process.stdin.write(text + "\n")
    process.stdin.flush()
