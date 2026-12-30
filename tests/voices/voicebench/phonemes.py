"""English text to the sounds that Kokoro reads, without eSpeak NG.

Kokoro does not read letters. Most programs turn text into sounds with eSpeak NG, which is
under the GPL. This uses the word lists of Misaki instead, by Kokoro's author, under the
Apache licence. A word in neither list is split into two known words, or else spelled out.
"""

import json
import re

from . import files

ONES = (
    "zero one two three four five six seven eight nine ten eleven twelve thirteen "
    "fourteen fifteen sixteen seventeen eighteen nineteen"
).split()
TENS = "twenty thirty forty fifty sixty seventy eighty ninety".split()


def number(value):
    """A whole number in words. From a million on, digit by digit."""
    if value < 20:
        return ONES[value]
    if value < 100:
        rest = value % 10
        return TENS[value // 10 - 2] + (f" {ONES[rest]}" if rest else "")
    for size, name in ((1000, "thousand"), (100, "hundred")):
        if size <= value < 1_000_000:
            rest = value % size
            return f"{number(value // size)} {name}" + (f" {number(rest)}" if rest else "")
    return " ".join(ONES[int(digit)] for digit in str(value))


def load():
    words = {}
    for name in ("us_silver.json", "us_gold.json"):  # The better list wins.
        with open(files.find("misaki", name), encoding="utf-8") as file:
            for word, sounds in json.load(file).items():
                # Some words sound different as a verb or a noun. Take the usual one.
                sounds = sounds["DEFAULT"] if isinstance(sounds, dict) else sounds
                if sounds:
                    words[word] = sounds
    return words


class Reader:
    def __init__(self, words):
        self.words = words
        self.unknown = []

    def look_up(self, word):
        for form in (word, word.lower(), word.capitalize()):
            if form in self.words:
                return self.words[form]
        return self.with_ending(word.lower())

    def with_ending(self, word):
        """Plurals and past forms, which the lists leave out when they are regular."""
        if word.endswith("'s"):
            word = word[:-2] + "s"
        for ending, stems in (
            ("s", (word[:-1], word[:-2])),
            ("ed", (word[:-2], word[:-1], word[:-3])),
            ("ing", (word[:-3], word[:-3] + "e", word[:-4])),
        ):
            if not word.endswith(ending):
                continue
            for stem in stems:
                if len(stem) > 1 and stem in self.words:
                    sounds = self.words[stem]
                    if ending == "ing":
                        return sounds + "ɪŋ"
                    if ending == "ed":
                        return sounds + ("ᵻd" if sounds[-1] in "td" else
                                         "t" if sounds[-1] in "pkfθʃsʧ" else "d")
                    return sounds + ("ᵻz" if sounds[-1] in "szʃʒʧʤ" else
                                     "s" if sounds[-1] in "ptkfθ" else "z")
        return None

    def split(self, word):
        """An unknown word as two known ones, as even as possible."""
        for cut in sorted(range(3, len(word) - 2), key=lambda at: abs(at - len(word) / 2)):
            parts = [self.look_up(word[:cut]), self.look_up(word[cut:])]
            if all(parts):
                return "".join(parts)
        return None

    def spell(self, word):
        return " ".join(filter(None, (self.words.get(letter.upper()) for letter in word)))

    def read(self, text):
        text = text.replace("’", "'")
        text = re.sub(r"(?<=\d),(?=\d{3})", "", text)
        text = re.sub(r"\d+", lambda found: f" {number(int(found[0][:15]))} ", text)
        sounds = []
        for part in re.findall(r"[^\W\d_]+(?:'[^\W\d_]+)*|[.,!?;:]", text):
            if part in ".,!?;:":
                if sounds:
                    sounds[-1] += part
                continue
            found = self.look_up(part)
            if not found:
                self.unknown.append(part)
                found = self.split(part) or self.spell(part)
            if found:
                sounds.append(found)
        return " ".join(sounds)
