import unittest

import gaps


class GapsTest(unittest.TestCase):
    def test_finds_the_gap_around_a_move(self):
        said = [{"t": t, "voice": t} for t in [*range(40, 2000, 40), *range(5000, 9000, 40)]]
        times = gaps.arrivals(said, "voice")
        self.assertEqual(gaps.gaps(times, 1990, 8000), [(1960, 5000)])
        self.assertEqual(gaps.gaps(times, 5000, 8000), [])

    def test_silence_is_no_gap(self):
        times = [*range(0, 4000, 410), *range(7000, 9000, 410)]
        self.assertEqual(gaps.gaps(times, 1000, 8000, gaps.SILENT), [(3690, 7000)])

    def test_still_gone_at_the_end(self):
        self.assertEqual(gaps.gaps([100, 200], 150, 9000), [(200, 9000)])
        self.assertEqual(gaps.gaps([], 150, 9000), [(150, 9000)])

    def test_a_new_connection_is_no_arrival_until_something_comes(self):
        said = [{"t": 1, "voice": 50}, {"t": 2, "voice": 0}, {"t": 3, "voice": 7}]
        self.assertEqual(gaps.arrivals(said, "voice"), [1, 3])

    def test_values_over_time(self):
        said = [{"t": 1, "phase": "inCall"}, {"t": 5, "phase": "reconnecting"}, {"t": 9, "x": 1}]
        self.assertEqual(gaps.value_at(said, "phase", 4), "inCall")
        self.assertEqual(gaps.value_at(said, "phase", 20), "reconnecting")
        self.assertIsNone(gaps.value_at(said, "phase", 0))
        self.assertEqual(
            gaps.first_after(said, "phase", 2, lambda phase: phase == "reconnecting"), 5
        )
        self.assertIsNone(gaps.first_after(said, "phase", 6, lambda phase: phase == "inCall"))

    def test_nine_of_ten(self):
        self.assertEqual(gaps.share(range(1, 11), 90), 9)
        self.assertEqual(gaps.share([3], 90), 3)
        self.assertEqual(gaps.share([1, 2, 3, 4], 50), 2)


if __name__ == "__main__":
    unittest.main()
