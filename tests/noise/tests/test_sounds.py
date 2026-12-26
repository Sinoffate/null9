import io
import unittest
import zipfile
from pathlib import Path
from tempfile import TemporaryDirectory

import numpy as np

from noisebench import sounds


class LevelTest(unittest.TestCase):
    def test_sets_the_loudness_of_the_sounding_part(self):
        sound = np.concatenate([np.full(48000, 0.5), np.zeros(48000)])
        level = sounds.at_level(sound, -26)
        self.assertAlmostEqual(20 * np.log10(level[0]), -26, places=3)
        self.assertEqual(level[-1], 0)


class RumbleTest(unittest.TestCase):
    def test_removes_what_is_below_a_voice_and_keeps_the_voice(self):
        time = np.arange(48000 * 2) / 48000
        rumble, voice = np.sin(2 * np.pi * 30 * time), np.sin(2 * np.pi * 300 * time)
        middle = slice(24000, 72000)
        left = sounds.without_rumble(rumble + voice)[middle]
        np.testing.assert_allclose(left, voice[middle], atol=0.02)


class MixTest(unittest.TestCase):
    def test_puts_the_noise_the_asked_amount_below_the_voice(self):
        voice, noise = np.full(48000, 0.1), np.full(48000, 0.7)
        added = sounds.mix(voice, noise, 20) - voice
        np.testing.assert_allclose(added, 0.01)

    def test_repeats_noise_that_is_shorter_than_the_voice(self):
        mixed = sounds.mix(np.full(48000, 0.1), np.full(1000, 0.7), 20)
        np.testing.assert_allclose(mixed, 0.11)


class MemberTest(unittest.TestCase):
    def test_reads_one_file_without_reading_the_whole_archive(self):
        with TemporaryDirectory() as folder:
            path = Path(folder, "a.zip")
            with zipfile.ZipFile(path, "w") as archive:
                archive.writestr("big", bytes(3_000_000))
                archive.writestr("wanted", b"voice")
            data = path.read_bytes()
        read = []

        def part(first, last):
            read.append(last - first)
            return data[first:last]

        self.assertEqual(sounds.member(len(data), part, "wanted"), b"voice")
        self.assertLess(sum(read), 1_000_000)


class PinnedTest(unittest.TestCase):
    def test_refuses_changed_data(self):
        with self.assertRaises(ValueError):
            sounds.pinned("test", "0" * 64, lambda: io.BytesIO(b"tampered").read())


if __name__ == "__main__":
    unittest.main()
