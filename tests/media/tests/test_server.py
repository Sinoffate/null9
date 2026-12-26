import unittest

import jwt

from callbench import server


class TokenTest(unittest.TestCase):
    def test_token_lets_one_person_into_one_room(self):
        keys = server.Keys.random()
        claims = jwt.decode(
            server.token(keys, "alice", "room-1"), keys.secret, algorithms=["HS256"]
        )
        self.assertEqual(claims["iss"], keys.key)
        self.assertEqual(claims["sub"], "alice")
        self.assertEqual(claims["video"], {"roomJoin": True, "room": "room-1"})
        self.assertLessEqual(claims["exp"] - claims["nbf"], 600)

    def test_every_run_gets_new_keys(self):
        self.assertNotEqual(server.Keys.random().secret, server.Keys.random().secret)


class ConfigTest(unittest.TestCase):
    SHIPPED = {
        "port": 7880,
        "rtc": {"udp_port": 7882, "tcp_port": 7881, "advertise_internal_ip": True},
        "turn": {"enabled": True, "udp_port": 3478},
    }

    def test_keeps_the_shipped_settings_except_for_addresses(self):
        local = server.local_config(self.SHIPPED)
        self.assertEqual(local["rtc"]["udp_port"], 7882)
        self.assertEqual(local["turn"], self.SHIPPED["turn"])

    def test_puts_media_behind_the_relay(self):
        rtc = server.local_config(self.SHIPPED)["rtc"]
        self.assertEqual(rtc["node_ip"], server.RELAY_IP)
        self.assertEqual(rtc["ips"], {"includes": [f"{server.SERVER_IP}/32"]})
        # Anything else would give the call a way around the relay.
        self.assertEqual(rtc["tcp_port"], 0)
        self.assertFalse(rtc["advertise_internal_ip"])

    def test_leaves_the_shipped_settings_untouched(self):
        server.local_config(self.SHIPPED)
        self.assertEqual(self.SHIPPED["rtc"]["tcp_port"], 7881)


if __name__ == "__main__":
    unittest.main()
