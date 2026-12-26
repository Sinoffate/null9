import unittest

import numpy as np

from noisebench import scores

RATE = 48000


def noise(seconds, level=0.1, seed=1):
    return np.random.default_rng(seed).normal(0, level, int(RATE * seconds))


def talking(seconds=4):
    """Half a second of sound, then half a second of silence, and so on."""
    sound = noise(seconds)
    sound[np.arange(len(sound)) // (RATE // 2) % 2 == 1] = 0
    return sound


def later(sound, samples):
    return np.concatenate([np.zeros(samples), sound])[: len(sound)]


class DelayTest(unittest.TestCase):
    def test_finds_how_late_the_output_is(self):
        self.assertEqual(scores.delay_samples(talking(), later(talking(), 1920)), 1920)

    def test_finds_the_delay_when_the_sound_is_quieter_and_inverted(self):
        self.assertEqual(scores.delay_samples(talking(), -0.2 * later(talking(), 480)), 480)

    def test_undoing_the_delay_gives_back_the_original_timing(self):
        undone = scores.undo_delay(later(talking(), 960), 960)
        self.assertEqual(len(undone), len(talking()))
        np.testing.assert_array_equal(undone[:-960], talking()[:-960])


class NoiseRemovedTest(unittest.TestCase):
    def test_counts_only_what_is_left_between_words(self):
        voice, hiss = talking(), noise(4, 0.01, seed=2)
        # Louder during words, a tenth as strong between them.
        heard = np.where(voice == 0, 0.1 * hiss, 3 * voice)
        self.assertAlmostEqual(scores.noise_removed_db(voice, voice + hiss, heard), 20, delta=0.1)

    def test_is_zero_when_nothing_was_done(self):
        mixed = talking() + noise(4, 0.01, seed=2)
        self.assertAlmostEqual(scores.noise_removed_db(talking(), mixed, mixed), 0)

    def test_total_silence_gives_a_number_that_can_be_averaged(self):
        mixed = talking() + noise(4, 0.01, seed=2)
        self.assertEqual(scores.noise_removed_db(talking(), mixed, 0 * mixed), 80)


class VoiceLostTest(unittest.TestCase):
    def test_is_zero_for_untouched_sound(self):
        self.assertEqual(scores.voice_lost(talking(), talking()), 0)

    def test_ignores_a_small_change_in_loudness(self):
        self.assertEqual(scores.voice_lost(talking(), 0.6 * talking()), 0)

    def test_is_the_share_of_the_sound_that_went_missing(self):
        heard = talking()
        heard[: RATE // 2] = 0  # One of the four half-seconds with sound.
        self.assertAlmostEqual(scores.voice_lost(talking(), heard), 0.25, delta=0.01)


class ListenerScoreTest(unittest.TestCase):
    def test_uses_the_published_curves(self):
        voice, background, overall = scores.published_scale(3.0, 3.0, 3.0)
        self.assertAlmostEqual(voice, 2.9120, places=3)
        self.assertAlmostEqual(background, 3.2464, places=3)
        self.assertAlmostEqual(overall, 2.7835, places=3)

    def test_repeats_a_short_clip_to_fill_the_window(self):
        windows = scores.listener_windows(np.arange(16000 * 4))
        self.assertEqual([len(w) for w in windows], [144160] * len(windows))
        self.assertEqual(windows[0][16000 * 4], 0)


if __name__ == "__main__":
    unittest.main()
