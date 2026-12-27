import asyncio
import time
import unittest

from callbench.impair import Impairment, Resends, UdpRelay


class Echo(asyncio.DatagramProtocol):
    def connection_made(self, transport):
        self.transport = transport

    def datagram_received(self, data, addr):
        self.transport.sendto(data, addr)


class Client(asyncio.DatagramProtocol):
    def __init__(self):
        self.arrivals = {}

    def datagram_received(self, data, addr):
        self.arrivals[int(data)] = time.monotonic()


async def round_trip(impairment, count, clients=1):
    """Send numbered packets through the relay to an echo server and back."""
    loop = asyncio.get_running_loop()
    echo, _ = await loop.create_datagram_endpoint(Echo, local_addr=("127.0.0.1", 0))
    relay = await UdpRelay.start(
        ("127.0.0.1", 0), echo.get_extra_info("sockname"), impairment
    )
    pairs = [
        await loop.create_datagram_endpoint(Client, remote_addr=relay.address)
        for _ in range(clients)
    ]
    sent = {}
    for number in range(count):
        sent[number] = time.monotonic()
        for index, (transport, _) in enumerate(pairs):
            transport.sendto(str(number + index * 100000).encode())
        await asyncio.sleep(0.001)
    await asyncio.sleep(0.3)
    for transport, _ in pairs:
        transport.close()
    await relay.close()
    echo.close()
    return sent, [client.arrivals for _, client in pairs], relay


def rtp(number, payload, stream=1, extension=b"", marks=0):
    words = len(extension) // 4
    return (
        bytes([0x90 if extension else 0x80, 111])
        + number.to_bytes(2) + bytes(4) + stream.to_bytes(4)
        + (b"\xbe\xde" + words.to_bytes(2) + extension if extension else b"")
        + payload + bytes([marks]) * 16
    )


class ResendsTest(unittest.TestCase):
    def count(self, *packets):
        resends = Resends()
        for packet in packets:
            resends.add(packet)
        return resends.same, resends.changed

    def test_counts_packets_that_are_sent_again_unchanged(self):
        self.assertEqual(self.count(rtp(1, b"abc"), rtp(2, b"def"), rtp(1, b"abc")), (1, 0))

    def test_notices_a_packet_that_was_encrypted_again(self):
        self.assertEqual(self.count(rtp(1, b"abc"), rtp(1, b"abd")), (0, 1))
        self.assertEqual(self.count(rtp(1, b"abc"), rtp(1, b"abcd")), (0, 1))

    def test_the_header_and_the_signature_over_it_may_change(self):
        first = rtp(1, b"abc", extension=b"1234", marks=1)
        self.assertEqual(self.count(first, rtp(1, b"abc", extension=b"12345678", marks=2)), (1, 0))

    def test_tells_streams_apart(self):
        self.assertEqual(self.count(rtp(1, b"abc"), rtp(1, b"xyz", stream=2)), (0, 0))

    def test_ignores_everything_else(self):
        report = bytes([0x80, 200]) + bytes(40)
        self.assertEqual(self.count(report, report, b"", b"\x16" * 40, b"\x16" * 40), (0, 0))


class UdpRelayTest(unittest.TestCase):
    def test_a_clean_link_delivers_everything(self):
        _, [arrivals], _ = asyncio.run(round_trip(Impairment(), 100))
        self.assertEqual(sorted(arrivals), list(range(100)))

    def test_each_client_gets_only_its_own_replies(self):
        _, [first, second], _ = asyncio.run(round_trip(Impairment(), 20, clients=2))
        self.assertEqual(sorted(first), list(range(20)))
        self.assertEqual(sorted(second), list(range(100000, 100020)))

    def test_delay_is_added_in_each_direction(self):
        sent, [arrivals], _ = asyncio.run(round_trip(Impairment(delay_ms=40), 50))
        fastest = min(arrivals[n] - sent[n] for n in arrivals)
        self.assertGreaterEqual(fastest, 0.080)
        self.assertLess(fastest, 0.120)

    def test_loss_is_random_at_the_requested_rate_in_each_direction(self):
        _, [arrivals], relay = asyncio.run(round_trip(Impairment(loss=0.2, seed=7), 1000))
        self.assertAlmostEqual(len(arrivals) / 1000, 0.64, delta=0.05)
        self.assertAlmostEqual(relay.dropped / relay.received, 0.2, delta=0.03)

    def test_burst_loss_drops_neighbours_together(self):
        even = asyncio.run(round_trip(Impairment(loss=0.1, seed=3), 1500))[1][0]
        burst = asyncio.run(round_trip(Impairment(loss=0.1, burst=5, seed=3), 1500))[1][0]

        def runs(arrivals):
            missing = [n for n in range(1500) if n not in arrivals]
            starts = [n for n in missing if n - 1 in arrivals or n == 0]
            return len(missing) / len(starts)

        self.assertGreater(runs(burst), 2 * runs(even))

    def test_the_port_is_free_once_closed(self):
        async def twice():
            first = await UdpRelay.start(("127.0.0.1", 0), ("127.0.0.1", 9), Impairment())
            address = first.address
            await first.close()
            await (await UdpRelay.start(address, ("127.0.0.1", 9), Impairment())).close()

        asyncio.run(twice())

    def test_jitter_keeps_packets_in_order(self):
        _, [arrivals], _ = asyncio.run(round_trip(Impairment(jitter_ms=30, seed=1), 200))
        times = [arrivals[n] for n in range(200)]
        self.assertEqual(times, sorted(times))


if __name__ == "__main__":
    unittest.main()
