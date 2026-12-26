import unittest

import numpy as np

from callbench import analysis

RATE = 48000


def noise(seconds, seed=1):
    return np.random.default_rng(seed).normal(0, 0.1, int(RATE * seconds))


class DelayTest(unittest.TestCase):
    def test_finds_a_constant_delay(self):
        sent = noise(4)
        received = np.concatenate([np.zeros(2400), sent])[: len(sent)]
        delays = analysis.delays_ms(sent, received, RATE)
        self.assertGreaterEqual(len(delays), 3)
        for delay in delays:
            self.assertAlmostEqual(delay, 50.0, delta=0.1)

    def test_follows_a_delay_that_changes_during_the_call(self):
        sent = noise(6)
        early = np.concatenate([np.zeros(1920), sent])[: 3 * RATE]
        late = np.concatenate([np.zeros(5760), sent])[3 * RATE : 6 * RATE]
        delays = analysis.delays_ms(sent, np.concatenate([early, late]), RATE)
        self.assertAlmostEqual(delays[0], 40.0, delta=0.1)
        self.assertAlmostEqual(delays[-1], 120.0, delta=0.1)

    def test_skips_silence(self):
        sent = np.concatenate([noise(2), np.zeros(3 * RATE)])
        self.assertLessEqual(len(analysis.delays_ms(sent, sent, RATE)), 2)

    def test_reports_nothing_when_the_received_sound_is_unrelated(self):
        self.assertEqual(analysis.delays_ms(noise(4), noise(4, seed=2), RATE), [])


class GapTest(unittest.TestCase):
    def test_finds_the_longest_silence_that_was_not_in_the_original(self):
        sent = noise(3)
        received = sent.copy()
        received[RATE : RATE + RATE // 10] = 0
        received[2 * RATE : 2 * RATE + RATE // 4] = 0
        self.assertAlmostEqual(analysis.longest_gap_ms(sent, received, RATE), 250, delta=10)

    def test_a_pause_in_the_original_is_not_a_gap(self):
        sent = noise(3)
        sent[RATE : 2 * RATE] = 0
        self.assertEqual(analysis.longest_gap_ms(sent, sent, RATE), 0)

    def test_a_late_arrival_is_not_a_gap(self):
        sent = np.concatenate([np.zeros(RATE), noise(2), np.zeros(RATE)])
        received = np.concatenate([np.zeros(4800), sent])[: len(sent)]
        self.assertEqual(analysis.longest_gap_ms(sent, received, RATE), 0)


    def test_a_delay_that_grows_during_the_call_is_not_a_gap(self):
        # Half a second of sound, then a pause, over and over, like words.
        words = np.tile(np.concatenate([np.ones(RATE // 2), np.zeros(RATE // 4)]), 8)
        sent = noise(6) * words
        early = np.concatenate([np.zeros(4800), sent])[: 3 * RATE]
        late = np.concatenate([np.zeros(9600), sent])[3 * RATE : 6 * RATE]
        received = np.concatenate([early, late])
        self.assertEqual(analysis.longest_gap_ms(sent, received, RATE), 0)


class SummaryTest(unittest.TestCase):
    def test_gives_median_and_95th_percentile(self):
        self.assertEqual(
            analysis.summary(list(range(1, 101))), {"median": 50.5, "p95": 95.0, "max": 100.0}
        )

    def test_empty_input_has_no_numbers(self):
        self.assertIsNone(analysis.summary([]))


if __name__ == "__main__":
    unittest.main()
