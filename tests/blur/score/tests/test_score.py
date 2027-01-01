import tempfile
import unittest
from pathlib import Path
from unittest import mock

import cv2
import numpy as np

from blurscore import effect, files, scenes


def person():
    place = np.zeros((360, 640), np.uint8)
    place[100:, 200:400] = 1
    return place


class Leak(unittest.TestCase):
    def test_exact_mask_shows_nothing(self):
        self.assertEqual(effect.leak(person() * 255, person()), (0, 0, 0))

    def test_counts_the_room_but_not_the_edge(self):
        kept = person() * 255
        kept[100:, 395:405] = 255
        self.assertEqual(effect.leak(kept, person())[:2], (0, 0))
        kept[10:60, 10:60] = 255
        shows, patch, lost = effect.leak(kept, person())
        self.assertAlmostEqual(patch, 2500 / person().size)
        self.assertGreater(shows, patch)
        self.assertEqual(lost, 0)

    def test_only_the_largest_patch_counts(self):
        kept = person() * 255
        kept[10:20, 10:20] = kept[10:20, 30:50] = 255
        self.assertAlmostEqual(effect.leak(kept, person())[1], 200 / person().size)

    def test_finds_a_person_who_is_gone(self):
        shows, _, lost = effect.leak(np.zeros((360, 640), np.uint8), person())
        self.assertEqual((shows, lost), (0, 1))

    def test_without_a_person_everything_is_the_room(self):
        nobody = np.zeros((360, 640), np.uint8)
        self.assertEqual(effect.leak(nobody + 255, nobody), (1, 1, 0))

    def test_someone_else(self):
        kept = np.zeros((360, 640), np.uint8)
        kept[100:, 200:300] = 200
        self.assertEqual(effect.shown(kept, person()), 0.5)


class Scenes(unittest.TestCase):
    def test_cuts_out_a_person_in_front_of_a_wall(self):
        x = np.linspace(170, 200, 768)
        wall = np.repeat(np.tile(x, (432, 1))[..., None], 3, 2).astype(np.uint8)
        place = np.zeros((432, 768), np.uint8)
        cv2.ellipse(place, (384, 200), (70, 90), 0, 0, 360, 1, -1)
        cv2.ellipse(place, (384, 432), (160, 150), 0, 0, 360, 1, -1)
        wall[place == 1] = (90, 50, 40)
        found = scenes.cut_out(wall)
        self.assertGreater((found == place).mean(), 0.99)

    def test_the_one_behind_stays_in_the_picture(self):
        width, height = scenes.SIZE
        whole = np.ones((height, width), np.uint8)
        picture = np.full((height, width, 3), 9, np.uint8)
        for at, column in [(0, 0), (1, width - 1)]:
            shown, place = scenes.far_behind(picture, whole, at)
            self.assertEqual(place[:, column].sum(), height * 2 // 5)
            self.assertEqual((shown[place == 1] == 9).all(), True)
            self.assertEqual(shown[place == 0].max(), 0)


class Files(unittest.TestCase):
    def test_every_file_has_a_hash(self):
        rows = files.listed()
        self.assertEqual(len({row["id"] for row in rows}), len(rows))
        for row in rows:
            self.assertRegex(row["sha256"], "^[0-9a-f]{64}$")
            self.assertEqual(bool(row["mask"]), row["use"] in ("person", "holds"))
            self.assertEqual(bool(row["mask_sha256"]), bool(row["mask"]))

    def test_another_file_is_refused(self):
        with self.assertRaises(SystemExit):
            files.save("x", b"something else", "0" * 64)

    def test_names_the_photos_that_are_missing(self):
        with tempfile.TemporaryDirectory() as folder:
            with mock.patch.object(files, "SAVED", Path(folder)):
                with self.assertRaises(SystemExit):
                    files.get_all()
            names = (Path(folder) / "photos.txt").read_text().split()
        self.assertEqual(len(names), len(files.listed()))
        self.assertRegex(names[0], "^(test|validation)/[0-9a-f]{16}$")


if __name__ == "__main__":
    unittest.main()
