"""Puts people from recordings into photos of rooms, so that it is known where the room is.

The recordings show one person each in front of a plain wall, which makes them easy to cut out.
"""

import cv2
import numpy as np

SIZE = (1280, 720)


def difference_from_wall(picture):
    """How much each dot differs from a smooth wall through the edges of the picture."""
    lab = cv2.cvtColor(picture, cv2.COLOR_BGR2LAB)
    lab = cv2.GaussianBlur(lab, (5, 5), 0).astype(np.float32)
    height, width = lab.shape[:2]
    y, x = np.mgrid[0:height:4, 0:width:4].astype(np.float32)
    y, x = y / height - 0.5, x / width - 0.5
    shape = np.stack(
        [np.ones_like(x), x, y, x * x, x * y, y * y, x**3, x * x * y, x * y * y, y**3], -1
    )
    wall = np.zeros((height, width), bool)
    wall[: height // 8] = True
    wall[: height * 3 // 4, : width // 16] = True
    wall[: height * 3 // 4, -width // 16 :] = True
    for _ in range(4):
        few = wall[::4, ::4]
        fit = np.linalg.lstsq(shape[few], lab[::4, ::4][few], rcond=None)[0]
        smooth = cv2.resize((shape @ fit).astype(np.float32), (width, height))
        apart = np.abs(lab - smooth) @ np.array([0.5, 2, 1.5], np.float32)
        wall = cv2.erode((apart < 12).astype(np.uint8), np.ones((15, 15))) > 0
    return apart


def cut_out(picture):
    """1 where the person is, and 0 on the wall."""
    apart = difference_from_wall(picture)
    guess = np.select(
        [apart > 45, apart > 18, apart < 8],
        [cv2.GC_FGD, cv2.GC_PR_FGD, cv2.GC_BGD], cv2.GC_PR_BGD,
    ).astype(np.uint8)
    cv2.setRNGSeed(1)
    cv2.grabCut(
        picture, guess, None, np.zeros((1, 65)), np.zeros((1, 65)), 3, cv2.GC_INIT_WITH_MASK
    )
    person = np.isin(guess, [cv2.GC_FGD, cv2.GC_PR_FGD]).astype(np.uint8)
    person = cv2.morphologyEx(person, cv2.MORPH_OPEN, np.ones((3, 3), np.uint8))
    for value, least in [(1, 0.03), (0, 0.01)]:
        _, parts, sizes, _ = cv2.connectedComponentsWithStats((person == value).astype(np.uint8))
        small = sizes[:, cv2.CC_STAT_AREA] < least * person.size
        small[0] = False
        person[small[parts]] = 1 - value
    return person


def people(file, step):
    """Every `step`th picture of a recording, in the size of a camera, with the cut-out."""
    recording = cv2.VideoCapture(str(file))
    found = []
    while recording.grab():
        if int(recording.get(cv2.CAP_PROP_POS_FRAMES)) % step == 0:
            _, picture = recording.retrieve()
            person = cut_out(picture)
            found.append((cv2.resize(picture, SIZE), cv2.resize(person, SIZE)))
    return found


def room(file):
    picture = cv2.imread(str(file))
    height, width = picture.shape[:2]
    used = min(height, width * SIZE[1] // SIZE[0])
    wide = used * SIZE[0] // SIZE[1]
    top, left = (height - used) // 2, (width - wide) // 2
    return cv2.resize(
        picture[top : top + used, left : left + wide], SIZE, interpolation=cv2.INTER_AREA
    )


def put_into(behind, picture, person):
    soft = cv2.GaussianBlur(person.astype(np.float32), (0, 0), 1.5)[..., None]
    return (behind * (1 - soft) + picture * soft + 0.5).astype(np.uint8)


def darken(picture, random):
    """About a quarter of the light, and the noise that a camera has then."""
    noise = random.normal(0, 6, picture.shape)
    return np.clip(picture * 0.25 + noise, 0, 255).astype(np.uint8)


def far_behind(picture, person, at):
    """Someone small in the back of the room. `at` goes from 0, at the left, to 1."""
    width, height = SIZE[0] * 2 // 5, SIZE[1] * 2 // 5
    small, mask = cv2.resize(picture, (width, height)), cv2.resize(person, (width, height))
    whole, place = np.zeros_like(picture), np.zeros_like(person)
    left, top = round(at * (SIZE[0] - width)), SIZE[1] * 3 // 10
    whole[top : top + height, left : left + width] = small
    place[top : top + height, left : left + width] = mask
    return whole, place
