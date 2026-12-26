import unittest

import numpy as np

from callbench import sounds


class PausesTest(unittest.TestCase):
    def test_each_repeat_is_followed_by_faint_noise_instead_of_nothing(self):
        word = np.full((1000, 2), 0.5)
        heard = sounds.with_pauses(word, seconds=0.5)
        self.assertEqual(len(heard), 1000 + sounds.RATE // 2)
        quiet = heard[1000:]
        self.assertAlmostEqual(np.sqrt(np.mean(quiet**2)), sounds.ROOM_NOISE, delta=1e-4)

    def test_the_noise_is_the_same_every_time(self):
        word = np.zeros((10, 2))
        first, second = (sounds.with_pauses(word, seconds=0.1) for _ in range(2))
        np.testing.assert_array_equal(first, second)

    def test_only_the_words_are_scored(self):
        word = np.full((1000, 2), 0.5)
        clip = np.tile(sounds.with_pauses(word, seconds=0.1), (3, 1))
        spoken = sounds.words(clip, seconds=0.1, repeat=3)
        self.assertEqual(len(spoken), 3000)
        self.assertGreater(spoken.min(), 0.4)

    def test_a_clip_without_pauses_is_scored_whole(self):
        clip = np.ones((1000, 2))
        self.assertEqual(len(sounds.words(clip, seconds=0, repeat=3)), 1000)


if __name__ == "__main__":
    unittest.main()
