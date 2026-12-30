import unittest

from voicebench.phonemes import Reader, number

LETTERS = {"B": "bi", "R": "ɑɹ", "G": "ʤi"}


class PhonemesTest(unittest.TestCase):
    def reader(self, **words):
        return Reader({**LETTERS, **words})

    def test_numbers(self):
        for value, text in (
            (0, "zero"),
            (23, "twenty three"),
            (40, "forty"),
            (105, "one hundred five"),
            (2026, "two thousand twenty six"),
            (1_000_000, "one zero zero zero zero zero zero"),
        ):
            self.assertEqual(number(value), text)

    def test_reads_numbers_in_a_line(self):
        reader = self.reader(five="fIv", thousand="θWzᵊnd")
        self.assertEqual(reader.read("5,000"), "fIv θWzᵊnd")

    def test_regular_endings(self):
        reader = self.reader(raid="ɹAd", heal="hil", boss="bɔs", jump="ʤʌmp")
        self.assertEqual(reader.read("raids"), "ɹAdz")
        self.assertEqual(reader.read("raided"), "ɹAdᵻd")
        self.assertEqual(reader.read("healing"), "hilɪŋ")
        self.assertEqual(reader.read("bosses"), "bɔsᵻz")
        self.assertEqual(reader.read("jumped"), "ʤʌmpt")
        self.assertEqual(reader.unknown, [])

    def test_unknown_words(self):
        reader = self.reader(door="dɔɹ", bell="bɛl")
        self.assertEqual(reader.read("doorbell"), "dɔɹbɛl")
        self.assertEqual(reader.read("brb"), "bi ɑɹ bi")
        self.assertEqual(reader.unknown, ["doorbell", "brb"])

    def test_keeps_marks_and_drops_the_rest(self):
        reader = self.reader(go="ɡO")
        self.assertEqual(reader.read("Go, go! 🎉"), "ɡO, ɡO!")
        self.assertEqual(reader.read("🎉 ..."), "")


if __name__ == "__main__":
    unittest.main()
