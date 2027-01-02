import unittest
import unittest.mock

from callbench import load, server

METRICS = """\
# HELP livekit_packet_total packets
livekit_packet_total{direction="incoming",transmission="initial"} 1000
livekit_packet_total{direction="outgoing",transmission="initial"} 2e+04
livekit_packet_total{direction="outgoing",transmission="retransmit"} 50
livekit_packet_bytes{direction="outgoing",transmission="initial"} 3e+06
livekit_participant_total{node_id="a"} 29
"""


def sample(seconds, cpu=0.0, memory=200.0, packets=0, sent=0):
    return load.Sample(seconds, cpu, memory, packets, sent)


class MetricsTest(unittest.TestCase):
    def test_adds_up_every_line_that_matches(self):
        self.assertEqual(
            load.total(METRICS, "livekit_packet_total", 'direction="outgoing"'), 20050
        )

    def test_does_not_mix_up_names(self):
        self.assertEqual(load.total(METRICS, "livekit_packet", ""), 0)

    def test_a_missing_number_is_zero(self):
        self.assertEqual(load.total(METRICS, "livekit_room_total"), 0)


class ResultTest(unittest.TestCase):
    def test_averages_over_the_whole_run(self):
        result = load.summary(
            [sample(0), sample(300, cpu=290), sample(600, cpu=300, packets=6e6, sent=7.5e9)],
            cores=2,
        )
        self.assertEqual(result.cpu, 0.25)
        self.assertEqual(result.packets_a_second, 10_000)
        self.assertEqual(result.mbps, 100)

    def test_reports_the_most_memory_ever_used(self):
        result = load.summary([sample(0, memory=300), sample(600, memory=200)], cores=2)
        self.assertEqual(result.memory_mb, 300)

    def test_growth_needs_an_hour_after_the_warm_up(self):
        short = [sample(second) for second in range(0, 3601, 10)]
        self.assertIsNone(load.summary(short, cores=2).growth)

    def test_growth_ignores_the_warm_up(self):
        run = [
            sample(second, memory=100 if second < 500 else 200 if second < 3000 else 230)
            for second in range(0, 4201, 10)
        ]
        self.assertAlmostEqual(load.summary(run, cores=2).growth, 0.15)

    def test_one_odd_sample_is_not_growth(self):
        run = [sample(second) for second in range(0, 4201, 10)]
        run[-1] = sample(4200, memory=400)
        self.assertEqual(load.summary(run, cores=2).growth, 0)


class TargetTest(unittest.TestCase):
    GOOD = {"cpu": 0.5, "memory_mb": 1000, "growth": 0.09, "packets_a_second": 1, "mbps": 1}

    def misses(self, **changes):
        return load.misses(load.Result(**{**self.GOOD, **changes}))

    def test_meets_the_plan(self):
        self.assertEqual(self.misses(), [])
        self.assertEqual(self.misses(growth=None), [])

    def test_names_each_target_that_is_missed(self):
        self.assertEqual(self.misses(cpu=0.51), ["processor"])
        self.assertEqual(self.misses(memory_mb=1025), ["memory"])
        self.assertEqual(self.misses(growth=0.1), ["memory growth"])


class SetupTest(unittest.TestCase):
    def test_a_call_has_one_screen_share_unless_cameras_are_asked_for(self):
        command = load.people("lk", "192.0.2.7", 60)
        self.assertIn("--no-simulcast", command)
        self.assertEqual(command[command.index("--layout") + 1], "5x5")
        self.assertEqual(load.Call().senders, load.TALKERS)

    def test_cameras_go_out_in_several_sizes(self):
        command = load.people("lk", "192.0.2.7", 60, load.Call(cameras=10))
        self.assertEqual(command[command.index("--video-publishers") + 1], "10")
        self.assertNotIn("--no-simulcast", command)
        self.assertEqual(load.Call(cameras=3).senders, load.TALKERS)
        self.assertEqual(load.Call(cameras=10).senders, 10)

    def test_small_shares_come_on_top_of_the_full_ones(self):
        call = load.Call(listeners=15, shares=1, small_shares=14)
        command = load.people("lk", "192.0.2.7", 60, call)
        self.assertEqual(command[command.index("--video-publishers") + 1], "18")
        self.assertEqual(command[command.index("--subscribers") + 1], "15")
        self.assertIn("--no-simulcast", command)

    def test_the_other_machine_gets_the_same_call(self):
        call = load.Call(listeners=15, cameras=0, shares=2, small_shares=3)
        with unittest.mock.patch("sys.argv", ["load", *call.options]):
            self.assertEqual(load.call_of(load.arguments()), call)

    def test_people_on_other_machines_can_reach_the_server(self):
        config = load.config(ConfigShipped, "192.0.2.7", "password")
        self.assertEqual(config["bind_addresses"], ["127.0.0.1", "192.0.2.7"])
        self.assertEqual(config["rtc"]["node_ip"], "192.0.2.7")
        self.assertEqual(config["rtc"]["udp_port"], 7882)
        self.assertEqual(config["turn"], ConfigShipped["turn"])

    def test_the_numbers_need_a_password(self):
        config = load.config(ConfigShipped, "127.0.0.1", "password")
        self.assertEqual(config["bind_addresses"], ["127.0.0.1"])
        self.assertEqual(config["prometheus"]["password"], "password")

    def test_the_secret_is_not_on_the_command_line(self):
        keys = server.Keys("key", "very-secret")
        self.assertNotIn("very-secret", " ".join(load.people("lk", "127.0.0.1", 600)))
        self.assertEqual(load.environment(keys)["LIVEKIT_API_SECRET"], "very-secret")


ConfigShipped = {
    "port": 7880,
    "bind_addresses": ["127.0.0.1"],
    "rtc": {"udp_port": 7882, "tcp_port": 7881, "advertise_internal_ip": True},
    "turn": {"enabled": True, "udp_port": 3478},
}

if __name__ == "__main__":
    unittest.main()
