import unittest

from callbench import report


def result(**changes):
    base = {
        "loss": 0.0,
        "delay_ms": {"median": 90.0, "p95": 100.0, "max": 110.0},
        "clips": {"speech": {"alone": 4.6, "call": 4.5, "gap_ms": 0}},
    }
    return {**base, **changes}


class LegLossTest(unittest.TestCase):
    def test_two_legs_add_up_to_the_requested_loss(self):
        leg = report.leg_loss(0.05)
        self.assertAlmostEqual(1 - (1 - leg) ** 2, 0.05)

    def test_no_loss_stays_no_loss(self):
        self.assertEqual(report.leg_loss(0), 0)


class MissesTest(unittest.TestCase):
    def test_a_good_call_misses_nothing(self):
        self.assertEqual(report.misses(result()), [])

    def test_slow_voice_is_a_miss(self):
        slow = result(delay_ms={"median": 121.0, "p95": 151.0, "max": 200.0})
        self.assertEqual(len(report.misses(slow)), 2)

    def test_the_delay_target_does_not_cover_packet_loss(self):
        slow = result(delay_ms={"median": 170.0, "p95": 190.0, "max": 200.0}, loss=0.05)
        self.assertEqual(report.misses(slow), [])

    def test_no_measured_delay_is_a_miss(self):
        self.assertEqual(len(report.misses(result(delay_ms=None))), 1)

    def test_quality_may_drop_further_when_packets_are_lost(self):
        clips = {"speech": {"alone": 4.6, "call": 4.2, "gap_ms": 60}}
        self.assertEqual(len(report.misses(result(clips=clips))), 1)
        self.assertEqual(report.misses(result(clips=clips, loss=0.05)), [])

    def test_a_long_gap_is_a_miss_even_with_loss(self):
        clips = {"speech": {"alone": 4.6, "call": 4.5, "gap_ms": 110}}
        self.assertEqual(len(report.misses(result(clips=clips, loss=0.05))), 1)

    def test_nothing_heard_is_a_miss(self):
        clips = {"speech": {"alone": 4.6, "call": 1.0, "gap_ms": None}}
        self.assertEqual(len(report.misses(result(clips=clips))), 2)

    def test_only_speech_has_a_quality_target(self):
        clips = {**result()["clips"], "band": {"alone": 4.6, "call": 3.0, "gap_ms": 0}}
        self.assertEqual(report.misses(result(clips=clips)), [])


if __name__ == "__main__":
    unittest.main()
