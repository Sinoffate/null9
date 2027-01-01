"""Runs pictures through the effect, and says what is left of the room."""

import subprocess
from pathlib import Path

import cv2
import numpy as np

PROGRAM = Path(__file__).resolve().parents[2] / "target/release/blur-trial"

# Edges are never exact. Only what is further away from the person counts as the room.
MARGIN = 0.03
# What someone would notice: 48 by 48 dots of a picture with 720 lines, all in one piece.
PATCH = 48 * 48 / (1280 * 720)
# Large enough for a whole object, 150 by 150 dots.
LARGE = 150 * 150 / (1280 * 720)


def run(pictures, what, kind):
    """Gives each picture as `what` makes it: blur, color, or mask."""
    height, width = pictures[0].shape[:2]
    sent = b"".join(
        cv2.cvtColor(picture, cv2.COLOR_BGR2YUV_I420).tobytes() for picture in pictures
    )
    came = subprocess.run(
        [PROGRAM, "play", kind, what, str(width), str(height)],
        input=sent, stdout=subprocess.PIPE, check=True,
    ).stdout
    lines = height if what == "mask" else height * 3 // 2
    came = np.frombuffer(came, np.uint8).reshape(len(pictures), lines, width)
    if what == "mask":
        return came
    return [cv2.cvtColor(one, cv2.COLOR_YUV2BGR_I420) for one in came]


def leak(kept, person):
    """`kept` is what the effect kept of each dot, and `person` is 1 where the person really is.

    Gives the part of the room that shows clearly, the part of the picture that its largest
    patch takes, and the part of the person that is gone.
    """
    size = 2 * round(MARGIN * min(person.shape)) + 1
    square = np.ones((size, size), np.uint8)
    room = cv2.dilate(person, square) == 0
    inside = cv2.erode(person, square, borderValue=1) == 1
    shows = (kept >= 128) & room
    _, _, patches, _ = cv2.connectedComponentsWithStats(shows.astype(np.uint8))
    largest = patches[1:, cv2.CC_STAT_AREA].max(initial=0) / person.size
    return (
        shows.sum() / max(room.sum(), 1),
        largest,
        ((kept < 128) & inside).sum() / max(inside.sum(), 1),
    )


def shown(kept, place):
    """The part of something at `place` that shows clearly."""
    return ((kept >= 128) & (place > 0)).sum() / max((place > 0).sum(), 1)
