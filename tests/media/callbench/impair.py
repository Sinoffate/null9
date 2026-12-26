"""A UDP relay that makes a good network behave like a bad one.

It runs without root and without kernel support, so the same test gives the
same network on any machine.
"""

import asyncio
import random
from dataclasses import dataclass


@dataclass(frozen=True)
class Impairment:
    """What happens to packets, applied separately in each direction."""

    delay_ms: float = 0
    jitter_ms: float = 0  # Up to this much is added on top of the delay.
    loss: float = 0  # Share of packets dropped, 0 to 1.
    burst: float = 1  # Average number of packets lost in a row.
    seed: int = 0


class _Direction:
    """Decides the fate of each packet going one way for one client."""

    def __init__(self, impairment, seed):
        self._impairment = impairment
        self._random = random.Random(seed)
        self._losing = False
        self._last_due = 0.0

    def drops(self):
        loss, burst = self._impairment.loss, self._impairment.burst
        if loss <= 0:
            return False
        if burst <= 1:
            return self._random.random() < loss
        # Two-state model: the odds of entering and leaving a bad patch are
        # chosen so that the overall loss and average run length come out right.
        leave = 1 / burst
        enter = leave * loss / (1 - loss)
        if self._losing:
            self._losing = self._random.random() >= leave
        else:
            self._losing = self._random.random() < enter
        return self._losing

    def due(self, now):
        extra = self._impairment.delay_ms + self._random.uniform(0, self._impairment.jitter_ms)
        # A queue never lets a later packet overtake an earlier one. The extra
        # microsecond is there because the event loop may swap equal times.
        self._last_due = max(self._last_due + 1e-6, now + extra / 1000)
        return self._last_due


class _Upstream(asyncio.DatagramProtocol):
    def __init__(self, relay, client):
        self._relay = relay
        self._client = client

    def datagram_received(self, data, addr):
        self._relay.from_server(self._client, data)


class UdpRelay(asyncio.DatagramProtocol):
    def __init__(self, server, impairment):
        self._server = server
        self._impairment = impairment
        self._clients = {}
        self._transport = None
        self._closed = asyncio.Event()
        self.received = 0
        self.dropped = 0

    @classmethod
    async def start(cls, listen, server, impairment):
        loop = asyncio.get_running_loop()
        _, relay = await loop.create_datagram_endpoint(
            lambda: cls(server, impairment), local_addr=listen
        )
        return relay

    @property
    def address(self):
        return self._transport.get_extra_info("sockname")

    def connection_made(self, transport):
        self._transport = transport

    def connection_lost(self, exc):
        self._closed.set()

    def datagram_received(self, data, addr):
        if addr not in self._clients:
            self._clients[addr] = self._open(addr)
        opening, up, _ = self._clients[addr]
        self._pass_on(up, lambda: self._send_up(opening, data))

    def from_server(self, addr, data):
        _, _, down = self._clients[addr]
        self._pass_on(down, lambda: self._transport.sendto(data, addr))

    async def close(self):
        for opening, _, _ in self._clients.values():
            if opening.done():
                opening.result()[0].close()
            else:
                opening.cancel()
        self._transport.close()
        await self._closed.wait()

    def _open(self, addr):
        opening = asyncio.ensure_future(
            asyncio.get_running_loop().create_datagram_endpoint(
                lambda: _Upstream(self, addr), remote_addr=self._server
            )
        )
        seed = self._impairment.seed * 1000 + len(self._clients) * 2
        return (
            opening,
            _Direction(self._impairment, seed),
            _Direction(self._impairment, seed + 1),
        )

    @staticmethod
    def _send_up(opening, data):
        opening.add_done_callback(
            lambda done: None if done.cancelled() else done.result()[0].sendto(data)
        )

    def _pass_on(self, direction, send):
        self.received += 1
        if direction.drops():
            self.dropped += 1
            return
        loop = asyncio.get_running_loop()
        loop.call_at(direction.due(loop.time()), send)
