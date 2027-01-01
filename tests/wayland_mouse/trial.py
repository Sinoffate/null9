#!/usr/bin/env python3
"""Tries on a real desktop whether it tells where the mouse is beside a shared picture.

Runs inside the session of the desktop, after build.sh. See README.md.
"""

import argparse
import json
import os
import random
import statistics
import subprocess
import sys
import threading
import time
from pathlib import Path

from gi.repository import Gio, GLib

HIDDEN, EMBEDDED, METADATA = 1, 2, 4
SCREEN, WINDOW = 1, 2
LEFT_BUTTON = 272
# Of the screen, which has to be 1920 x 1080.
MIDDLE = (960, 540)
# Where to click in the desktop's own window to share the first screen or the test window.
# In Plasma 6 a press on the last place is enough, and the ones before it hit nothing.
CLICKS = {
    ("GNOME", SCREEN): [(1241, 328)],
    ("GNOME", WINDOW): [(960, 450), (1241, 328)],
    ("KDE", SCREEN): [(1112, 540), (1148, 786), (782, 388)],
    ("KDE", WINDOW): [(806, 540), (1148, 786), (960, 388)],
}
# In milliseconds. A desktop can wait 25 seconds itself for a program that is missing here.
PATIENCE = 120000
PORTAL = "org.freedesktop.portal.Desktop"
PORTAL_PATH = "/org/freedesktop/portal/desktop"
CAST = "org.freedesktop.portal.ScreenCast"


def now():
    return time.clock_gettime_ns(time.CLOCK_MONOTONIC)


class GnomeHand:
    """Moves the mouse and clicks through Mutter's own interface for remote control."""

    NAME = "org.gnome.Mutter.RemoteDesktop"

    def __init__(self, bus, _programs):
        self.bus = bus
        self.session = self._call("/org/gnome/Mutter/RemoteDesktop", self.NAME, "CreateSession",
                                  None)[0]
        self._do("Start", None)
        # There is a mouse from the first step on, and apps need a moment to notice it.
        self.start_over()

    def _call(self, path, interface, method, values):
        return self.bus.call_sync(self.NAME, path, interface, method, values, None,
                                  Gio.DBusCallFlags.NONE, PATIENCE, None).unpack()

    def _do(self, method, values):
        return self._call(self.session, self.NAME + ".Session", method, values)

    def start_over(self):
        # It only knows steps, but against the corner the place is certain.
        self._do("NotifyPointerMotionRelative", GLib.Variant("(dd)", (-9999.0, -9999.0)))
        self.at = (0, 0)

    def move(self, x, y):
        step = (float(x - self.at[0]), float(y - self.at[1]))
        self.at = (x, y)
        sent = now()
        self._do("NotifyPointerMotionRelative", GLib.Variant("(dd)", step))
        return sent

    def click(self, x, y):
        self.move(x, y)
        time.sleep(0.2)
        for pressed in (True, False):
            self._do("NotifyPointerButton", GLib.Variant("(ib)", (LEFT_BUTTON, pressed)))
            time.sleep(0.1)


class KdeHand:
    """Moves the mouse and clicks through KWin's protocol for tests."""

    def __init__(self, _bus, programs):
        self.program = subprocess.Popen([programs / "kde_hand"], stdin=subprocess.PIPE,
                                        stdout=subprocess.PIPE, text=True)

    def _say(self, line):
        self.program.stdin.write(line + "\n")
        self.program.stdin.flush()
        return int(self.program.stdout.readline())

    def start_over(self):
        pass

    def move(self, x, y):
        return self._say(f"move {x} {y}")

    def click(self, x, y):
        self.move(x, y)
        time.sleep(0.2)
        self._say(f"click {LEFT_BUTTON}")


class NoHand:
    """For desktops that are only asked what they offer."""

    def __init__(self, _bus, _programs):
        pass

    def click(self, x, y):
        pass


def hand_for(desktop):
    return {"GNOME": GnomeHand, "KDE": KdeHand}.get(desktop, NoHand)


class Portal:
    """The desktop's own service for sharing, which every app has to ask."""

    def __init__(self, bus):
        self.bus = bus
        self.count = 0
        self.session = None

    def offers(self):
        answer = self.bus.call_sync(
            PORTAL, PORTAL_PATH, "org.freedesktop.DBus.Properties", "GetAll",
            GLib.Variant("(s)", (CAST,)), None, Gio.DBusCallFlags.NONE, PATIENCE, None)
        return answer.unpack()[0]

    def ask(self, method, kinds, before, options, while_waiting=None):
        self.count += 1
        token = f"null9trial{os.getpid()}x{self.count}"
        me = self.bus.get_unique_name()[1:].replace(".", "_")
        path = f"{PORTAL_PATH}/request/{me}/{token}"
        answers = []
        loop = GLib.MainLoop()

        def on_answer(_bus, _sender, _path, _interface, _signal, values):
            answers.append(values.unpack())
            loop.quit()

        listening = self.bus.signal_subscribe(
            PORTAL, "org.freedesktop.portal.Request", "Response", path, None,
            Gio.DBusSignalFlags.NONE, on_answer)
        options["handle_token"] = GLib.Variant("s", token)
        self.bus.call_sync(PORTAL, PORTAL_PATH, CAST, method,
                           GLib.Variant(f"({kinds}a{{sv}})", (*before, options)), None,
                           Gio.DBusCallFlags.NONE, PATIENCE, None)
        if while_waiting:
            threading.Thread(target=while_waiting, args=(answers,), daemon=True).start()
        GLib.timeout_add(PATIENCE, loop.quit)
        if not answers:
            loop.run()
        self.bus.signal_unsubscribe(listening)
        if not answers:
            raise TimeoutError(f"{method}: no answer")
        code, result = answers[0]
        if code:
            raise PermissionError(f"{method}: refused with {code}")
        return result

    def share(self, kind, mouse, answer_window):
        made = self.ask("CreateSession", "", (), {
            "session_handle_token": GLib.Variant("s", f"trial{os.getpid()}x{self.count}")})
        session = self.session = made["session_handle"]
        self.ask("SelectSources", "o", (session,), {
            "types": GLib.Variant("u", kind), "cursor_mode": GLib.Variant("u", mouse)})
        started = self.ask("Start", "os", (session, ""), {}, answer_window)
        node, about = started["streams"][0]
        _, files = self.bus.call_with_unix_fd_list_sync(
            PORTAL, PORTAL_PATH, CAST, "OpenPipeWireRemote",
            GLib.Variant("(oa{sv})", (session, {})), None, Gio.DBusCallFlags.NONE, PATIENCE, None,
            None)
        return files.get(0), node, about

    def close(self):
        self.bus.call_sync(PORTAL, self.session, "org.freedesktop.portal.Session", "Close", None,
                           None, Gio.DBusCallFlags.NONE, PATIENCE, None)


class Probe:
    """Reads what `probe` says about each buffer."""

    def __init__(self, programs, descriptor, node, name):
        self.program = subprocess.Popen([programs / "probe", str(descriptor), str(node), name],
                                        pass_fds=[descriptor], stdout=subprocess.PIPE, text=True)
        self.format = {}
        self.buffers = []
        self.reader = threading.Thread(target=self._read, daemon=True)
        self.reader.start()

    def _read(self):
        for line in self.program.stdout:
            if not line.endswith("}\n"):
                return  # It was ended in the middle of a line.
            told = json.loads(line)
            if "at" in told:
                self.buffers.append(told)
            else:
                self.format = told

    def last(self, key):
        return next((b[key] for b in reversed(self.buffers) if key in b), None)

    def end(self):
        self.program.terminate()
        self.program.wait()
        self.reader.join()


def place(buffer, what):
    """Where the buffer says the mouse is: beside the picture, or in one of two ways in it."""
    if what == "beside":
        return (buffer["x"], buffer["y"]) if buffer.get("id") else None
    return tuple(buffer[what]) if what in buffer else None


def delays(buffers, moves, what):
    """Milliseconds from each move until the first buffer that shows it, and how many never did."""
    # At rest after the first move, so this is the way from the screen to the picture.
    start, first = moves[0]
    rest = [place(b, what) for b in buffers if start < b["at"] < moves[1][0] and place(b, what)]
    if not rest:
        return [], len(moves) - 1
    shift = (rest[-1][0] - first[0], rest[-1][1] - first[1])
    found = []
    for (sent, to), (until, _) in zip(moves[1:], moves[2:]):
        for buffer in buffers:
            at = place(buffer, what)
            if sent < buffer["at"] < until and at and all(
                    abs(at[i] - to[i] - shift[i]) <= 1 for i in (0, 1)):
                found.append((buffer["at"] - sent) / 1e6)
                break
    return found, len(moves) - 2 - len(found)


def read_picture(path):
    with path.open("rb") as file:
        width, height = (int(part) for part in file.readline().split()[1:3])
        return width, height, bytearray(file.read())


def draw_mouse(name):
    """Draws the mouse into the saved picture, the way the share part would have to."""
    width, height, picture = read_picture(name.with_suffix(".ppm"))
    with name.with_suffix(".mouse").open("rb") as file:
        x, y, wide, high, tip_x, tip_y = (int(part) for part in file.readline().split())
        dots = file.read()
    for row in range(high):
        for column in range(wide):
            to_x, to_y = x - tip_x + column, y - tip_y + row
            if not (0 <= to_x < width and 0 <= to_y < height):
                continue
            dot = dots[(row * wide + column) * 4:][:4]
            at = (to_y * width + to_x) * 3
            for i in range(3):
                # The colors already hold how see-through they are.
                picture[at + i] = min(255, dot[i] + picture[at + i] * (255 - dot[3]) // 255)
    return width, height, picture


def compare(ours, theirs):
    """Our mouse against the one that the desktop draws into the picture itself."""
    width, height, mine = draw_mouse(ours)
    other_width, other_height, other = read_picture(theirs.with_suffix(".ppm"))
    if (width, height) != (other_width, other_height):
        return "the sizes differ"
    # The first 8 rows change in every picture.
    first = width * 8 * 3
    apart = [abs(a - b) for a, b in zip(mine[first:], other[first:]) if a != b]
    return f"{len(apart)} colors differ, by {max(apart, default=0)} of 255 at most"


def summary(values):
    if not values:
        return "never"
    values = sorted(values)
    return (f"{statistics.median(values):.1f} middle, "
            f"{values[int(len(values) * 0.95)]:.1f} 95 of 100, {values[-1]:.1f} worst")


class Trial:
    def __init__(self, options):
        self.bus = Gio.bus_get_sync(Gio.BusType.SESSION)
        self.options = options
        self.portal = Portal(self.bus)
        self.desktop = os.environ["XDG_CURRENT_DESKTOP"]
        self.hand = hand_for(self.desktop)(self.bus, options.programs)
        self.windows = []

    def window(self, *how):
        self.windows.append(subprocess.Popen([self.options.programs / "window", *how]))
        time.sleep(1.5)

    def answer(self, clicks, answers):
        """Presses the right things in the desktop's own window, like a person."""
        time.sleep(1)
        # That window can take its time, and then the first presses miss it.
        while clicks and not answers:
            time.sleep(1.5)
            for x, y in clicks:
                if not answers:
                    self.hand.click(x, y)
                    time.sleep(0.4)

    def share(self, kind, mouse, name, *how):
        """Shares a screen, or a window of 800 x 600 in its middle, and starts to read it."""
        if kind == WINDOW:
            self.window("size=800x600", *how)
        clicks = CLICKS.get((self.desktop, kind), [])
        descriptor, node, about = self.portal.share(
            kind, mouse, lambda answers: self.answer(clicks, answers))
        if kind == SCREEN:
            self.window(*how)
        probe = Probe(self.options.programs, descriptor, node, self.options.pictures / name)
        os.close(descriptor)
        # The first place is the middle, where both kinds of window are.
        self.hand.move(*MIDDLE)
        time.sleep(1.5)
        return probe, about

    def close_windows(self):
        for window in self.windows:
            window.kill()
            window.wait()
        self.windows.clear()

    def done(self, probe):
        probe.end()
        self.close_windows()
        # Ending the session closes the share.
        self.portal.close()
        time.sleep(1)
        # A window that took the mouse for itself has kept it in its place.
        self.hand.start_over()

    def measure(self, kind, mouse, *how):
        name = "-".join(["screen" if kind == SCREEN else "window",
                         "beside" if mouse == METADATA else "drawn", *how])
        probe, about = self.share(kind, mouse, name, *how)
        moves = [(now(), MIDDLE)]
        self.hand.move(MIDDLE[0] + 1, MIDDLE[1])
        self.hand.move(*MIDDLE)
        time.sleep(1)
        chance = random.Random(651)
        for _ in range(self.options.moves):
            to = (MIDDLE[0] + chance.randint(-300, 300), MIDDLE[1] + chance.randint(-200, 200))
            moves.append((self.hand.move(*to), to))
            # Not in step with the screen.
            time.sleep(chance.uniform(0.09, 0.14))
        until = now()
        self.hand.move(*MIDDLE)
        time.sleep(0.5)
        self.done(probe)
        whats = ["beside" if mouse == METADATA else "arrow"] + (["mark"] if "mark" in how else [])
        print(f"\n{name}: {probe.format}, {about}")
        span = [b for b in probe.buffers if moves[1][0] < b["at"] < moves[-1][0]]
        pictures = [b for b in span if "width" in b]
        seconds = (moves[-1][0] - moves[1][0]) / 1e9
        print(f"  {len(pictures) / seconds:.0f} pictures and {(len(span) - len(pictures)) / seconds:.0f}"
              f" buffers without a picture each second")
        moves.append((until, None))
        for what in whats:
            values, lost = delays(probe.buffers, moves, what)
            print(f"  {what}: {summary(values)}, {lost} not seen")
        shapes = [b["bitmap"] for b in probe.buffers if "bitmap" in b]
        print(f"  picture of the mouse: {len(shapes)} times, {shapes[:1]}")
        if "mark" in how:
            # In each picture that shows the square, is it where the mouse is said to be?
            pairs = [(place(b, "beside"), place(b, "mark")) for b in pictures]
            pairs = [(a, b) for a, b in pairs if a and b]
            same = sum(abs(a[0] - b[0]) <= 1 and abs(a[1] - b[1]) <= 1 for a, b in pairs)
            print(f"  the square is at the mouse in {same} of {len(pairs)} pictures")
        sys.stdout.flush()

    def edges(self, kind):
        """What it says when the mouse is outside, hidden, or taken by a game."""
        for how in ("plain", "hide", "lock"):
            probe, _ = self.share(kind, METADATA, f"edge-{how}", how)
            print(f"\n{'screen' if kind == SCREEN else 'window'}, {how}:")
            for name, to in (("inside", (MIDDLE[0] + 100, MIDDLE[1])), ("moved", MIDDLE),
                             ("outside", (60, 1000)), ("back", MIDDLE)):
                self.hand.move(*to)
                time.sleep(0.5)
                last = probe.buffers[-1] if probe.buffers else {}
                shape = probe.last("bitmap") or {}
                print(f"  {name}: id {last.get('id')}, place {last.get('x')},{last.get('y')},"
                      f" its picture {shape.get('width')} x {shape.get('height')},"
                      f" {shape.get('seen')} dots of it seen")
            self.done(probe)
        sys.stdout.flush()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("programs", type=Path, help="the folder that build.sh filled")
    parser.add_argument("--moves", type=int, default=100)
    parser.add_argument("--pictures", type=Path, default=Path("/tmp"))
    parser.add_argument("--kind", choices=("screen", "window"))
    parser.add_argument("--only", choices=("offers", "delays", "edges"))
    options = parser.parse_args()
    trial = Trial(options)
    offers = trial.portal.offers()
    print("the desktop offers:", offers)
    if options.only == "offers" or not offers["AvailableCursorModes"] & METADATA:
        return
    try:
        try_all(trial, options, offers)
    finally:
        trial.close_windows()


def try_all(trial, options, offers):
    kinds = [kind for kind in (SCREEN, WINDOW) if offers["AvailableSourceTypes"] & kind]
    if options.kind:
        kinds = [SCREEN if options.kind == "screen" else WINDOW]
    for kind in kinds:
        if options.only != "edges":
            trial.measure(kind, METADATA, "mark")
            trial.measure(kind, METADATA, "busy")
            trial.measure(kind, METADATA, "still")
            trial.measure(kind, EMBEDDED, "busy")
            trial.measure(kind, EMBEDDED, "still")
            kept = options.pictures / ("screen" if kind == SCREEN else "window")
            print("  the mouse as we would draw it:",
                  compare(Path(f"{kept}-beside-busy"), Path(f"{kept}-drawn-busy")))
        if options.only != "delays":
            trial.edges(kind)


if __name__ == "__main__":
    main()
