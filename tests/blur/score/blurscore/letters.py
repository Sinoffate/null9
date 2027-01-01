"""How large a letter on the wall has to be until it can be told through the blur."""

import string

import cv2
import numpy as np

from . import effect
from .scenes import SIZE

HEIGHTS = [15, 30, 60, 90, 120, 180]


def letter(which, lines):
    wall = np.full((SIZE[1], SIZE[0], 3), 200, np.uint8)
    font, scale = cv2.FONT_HERSHEY_SIMPLEX, lines / 21
    thick = max(1, round(lines / 7))
    (width, height), _ = cv2.getTextSize(which, font, scale, thick)
    place = ((SIZE[0] - width) // 2, (SIZE[1] + height) // 2)
    cv2.putText(wall, which, place, font, scale, (30, 30, 30), thick, cv2.LINE_AA)
    return wall


def light(pictures):
    """A light blur, as a comparison: 1 % of the lines."""
    return [cv2.GaussianBlur(picture, (0, 0), SIZE[1] / 100) for picture in pictures]


def guessed(make, lines, random):
    """The part of the alphabet that is guessed right from one blurred picture.

    This is the worst case: the one who guesses knows the blur, the font, the size and the exact
    place. Only the noise of the camera is unknown. A chance hit is 4 %.
    """
    plain = [letter(which, lines) for which in string.ascii_uppercase]
    noisy = [
        np.clip(one + random.normal(0, 3, one.shape), 0, 255).astype(np.uint8) for one in plain
    ]
    gray = [
        cv2.cvtColor(one, cv2.COLOR_BGR2GRAY).astype(np.float32) for one in make(plain + noisy)
    ]
    answers = np.array(gray[: len(plain)])
    right = [
        np.argmin(np.square(answers - one).mean((1, 2))) == at
        for at, one in enumerate(gray[len(plain) :])
    ]
    return np.mean(right)


def table():
    yield "Lines", "Our blur", "A light blur"
    random = np.random.default_rng(1)
    for lines in HEIGHTS:
        ours = guessed(lambda pictures: effect.run(pictures, "blur", "wide"), lines, random)
        yield lines, f"{ours:.0%}", f"{guessed(light, lines, random):.0%}"
