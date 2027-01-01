import unittest

from jamtrial import network

SDP = (
    "v=0\r\n"
    "m=application 9 UDP/DTLS/SCTP webrtc-datachannel\r\n"
    "c=IN IP4 0.0.0.0\r\n"
    "a=candidate:1 1 UDP 100 fe80::1 5000 typ host\r\n"
    "a=candidate:2 1 UDP 90 192.0.2.7 5001 typ host\r\n"
    "a=end-of-candidates\r\n"
    "a=mid:0\r\n"
)


class Addresses(unittest.TestCase):
    def test_takes_the_ipv4_address(self):
        self.assertEqual(network.own_address(SDP), "192.0.2.7:5001")

    def test_says_when_there_is_none(self):
        with self.assertRaises(ValueError):
            network.own_address(network.without_addresses(SDP))

    def test_nothing_but_the_relay_is_left(self):
        changed = network.only_address(SDP, "127.0.0.2:47000")
        self.assertEqual(network.own_address(changed), "127.0.0.2:47000")
        self.assertEqual(changed.count("a=candidate:"), 1)
        self.assertNotIn("192.0.2.7", changed)
        self.assertIn("a=mid:0", changed)
