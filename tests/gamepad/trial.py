"""Plays the friend and the game: sends messages to the made-up gamepad, and looks at what
Linux and SDL, the library that most games on Linux use for gamepads, see of it.

    python3 trial.py            checks everything, prints the button numbers and the delay
    python3 trial.py --play     keeps the gamepad alive, moving its left stick in a circle
"""

import argparse
import ctypes
import errno
import fcntl
import glob
import math
import os
import random
import select
import shutil
import socket
import statistics
import struct
import subprocess
import time

SOCKET = "/run/null9-gamepad-trial.sock"
NAME = "Null9 passed controller"
SIZE = 13
# In the order of the bits in a message, with SDL's name for each.
BUTTONS = [
    ("A", "a"), ("B", "b"), ("X", "x"), ("Y", "y"),
    ("Left shoulder", "leftshoulder"), ("Right shoulder", "rightshoulder"),
    ("Back", "back"), ("Start", "start"),
    ("Left stick pressed", "leftstick"), ("Right stick pressed", "rightstick"),
    ("Up", "dpup"), ("Down", "dpdown"), ("Left", "dpleft"), ("Right", "dpright"),
]  # fmt: skip
AXES = [("Left stick across", "leftx"), ("Left stick down", "lefty"),
        ("Right stick across", "rightx"), ("Right stick down", "righty"),
        ("Left trigger", "lefttrigger"), ("Right trigger", "righttrigger")]  # fmt: skip
EVENT = struct.Struct("qqHHi")
EV_KEY, EV_ABS = 1, 3
GONE = "gone"
CODES = {0x130: "BTN_SOUTH", 0x131: "BTN_EAST", 0x133: "BTN_NORTH", 0x134: "BTN_WEST",
         0x136: "BTN_TL", 0x137: "BTN_TR", 0x13A: "BTN_SELECT", 0x13B: "BTN_START",
         0x13D: "BTN_THUMBL", 0x13E: "BTN_THUMBR"}  # fmt: skip
ABS_CODES = {0: "ABS_X", 1: "ABS_Y", 2: "ABS_Z", 3: "ABS_RX", 4: "ABS_RY", 5: "ABS_RZ",
             0x10: "ABS_HAT0X", 0x11: "ABS_HAT0Y"}  # fmt: skip


def message(buttons=0, triggers=(0, 0), sticks=(0, 0, 0, 0)):
    return struct.pack("<BHBB4h", 1, buttons, *triggers, *sticks)


def connect():
    friend = socket.socket(socket.AF_UNIX, socket.SOCK_SEQPACKET)
    friend.connect(SOCKET)
    return friend


def devices():
    """The event files of our gamepad."""
    found = []
    for name in glob.glob("/sys/class/input/event*/device/name"):
        try:
            with open(name) as file:
                if file.read().strip() == NAME:
                    found.append("/dev/input/" + name.split("/")[4])
        except OSError:
            pass  # It went away just now.
    return found


def wait_for(condition, what, seconds=10.0):
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        if result := condition():
            return result
        time.sleep(0.01)
    raise AssertionError(f"Waited {seconds} seconds for: {what}")


class Pad:
    """A connected friend, and the gamepad as Linux shows it."""

    def __enter__(self):
        wait_for(lambda: not devices(), "the last gamepad to go away")
        self.friend = wait_for(self.accepted, "a free place")
        self.path = wait_for(devices, "a gamepad")[0]
        # Until then, the rules of the desktop have not given this person the right to read it.
        wait_for(lambda: os.access(self.path, os.R_OK), "the right to read it")
        self.events = os.open(self.path, os.O_RDONLY | os.O_NONBLOCK)
        return self

    @staticmethod
    def accepted():
        """systemd hangs up at once while it is still clearing up after the last friend."""
        friend = connect()
        try:
            friend.send(message())
            if not select.select([friend], [], [], 0.3)[0]:
                return friend
        except OSError:
            pass
        friend.close()

    def __exit__(self, *_):
        os.close(self.events)
        self.friend.close()

    def read(self, seconds=1.0):
        """The next events, without the marks between them, or nothing if none come. GONE if the
        gamepad went away, which counts as letting go of everything."""
        if not select.select([self.events], [], [], seconds)[0]:
            return []
        events = []
        try:
            # Up to the mark that a state is complete, which can come a moment later. If very much
            # changes at once, Linux puts another mark with a 1 in the middle.
            while not events or events[-1][2:] != (0, 0, 0):
                if select.select([self.events], [], [], 1)[0]:
                    events += EVENT.iter_unpack(os.read(self.events, EVENT.size * 1000))
        except OSError as error:
            if error.errno == errno.ENODEV:
                return GONE
            raise
        return [(k, c, v) for _, _, k, c, v in events if k]

    def capabilities(self, kind):
        """All codes of one kind that the gamepad can ever send."""
        bits = bytearray(96)
        fcntl.ioctl(self.events, 0x80004520 + kind | len(bits) << 16, bits)
        return {i for i in range(len(bits) * 8) if bits[i // 8] >> i % 8 & 1}

    def gone(self):
        wait_for(lambda: self.path not in devices(), "the gamepad to go away", 3)


class Sdl:
    """The gamepad part of SDL 2 or 3."""

    def __init__(self, version):
        self.version = version
        if version == 2:
            self.lib = lib = ctypes.CDLL("libSDL2-2.0.so.0")
            self.button_of = lib.SDL_GameControllerGetButtonFromString
            self.axis_of = lib.SDL_GameControllerGetAxisFromString
            self.button = lib.SDL_GameControllerGetButton
            self.axis = lib.SDL_GameControllerGetAxis
            self.update = lib.SDL_GameControllerUpdate
        else:
            self.lib = lib = ctypes.CDLL("libSDL3.so.0")
            self.button_of = lib.SDL_GetGamepadButtonFromString
            self.axis_of = lib.SDL_GetGamepadAxisFromString
            self.button = lib.SDL_GetGamepadButton
            self.axis = lib.SDL_GetGamepadAxis
            self.update = lib.SDL_UpdateGamepads
        self.button.argtypes = self.axis.argtypes = [ctypes.c_void_p, ctypes.c_int]
        self.button.restype = ctypes.c_uint8
        self.axis.restype = ctypes.c_int16
        lib.SDL_GetError.restype = ctypes.c_char_p
        # SDL 2 answers 0 when all is well, and SDL 3 the opposite.
        assert bool(lib.SDL_Init(0x2000)) == (version == 3), lib.SDL_GetError()
        self.pad = None

    def number(self):
        if self.version == 2:
            numbers = (ctypes.c_uint8 * 3)()
            self.lib.SDL_GetVersion(numbers)
            return ".".join(str(n) for n in numbers)
        n = self.lib.SDL_GetVersion()
        return f"{n // 1000000}.{n // 1000 % 1000}.{n % 1000}"

    def open(self):
        """Our gamepad, once SDL counts it as one, by its name."""
        lib = self.lib
        lib.SDL_PumpEvents()
        if self.version == 2:
            lib.SDL_GameControllerNameForIndex.restype = ctypes.c_char_p
            lib.SDL_GameControllerOpen.restype = ctypes.c_void_p
            for i in range(lib.SDL_NumJoysticks()):
                if lib.SDL_IsGameController(i) and lib.SDL_GameControllerNameForIndex(i) == NAME.encode():
                    self.pad = lib.SDL_GameControllerOpen(i)
        else:
            count = ctypes.c_int()
            lib.SDL_GetGamepads.restype = ctypes.POINTER(ctypes.c_uint32)
            lib.SDL_GetGamepadNameForID.restype = ctypes.c_char_p
            lib.SDL_OpenGamepad.restype = ctypes.c_void_p
            ids = lib.SDL_GetGamepads(ctypes.byref(count))
            for i in range(count.value):
                if lib.SDL_GetGamepadNameForID(ids[i]) == NAME.encode():
                    self.pad = lib.SDL_OpenGamepad(ids[i])
        return self.pad

    def held(self):
        """Every button and axis that is not at rest."""
        self.update()
        buttons = [n for _, n in BUTTONS if self.button(self.pad, self.button_of(n.encode()))]
        axes = [n for _, n in AXES if abs(self.axis(self.pad, self.axis_of(n.encode()))) > 100]
        return buttons + axes

    def sees(self, friend, sent, expected):
        """Sends one state until SDL shows it."""

        def look():
            friend.send(sent)
            return self.held() == expected

        try:
            wait_for(look, expected, 3)
        except AssertionError as error:
            raise AssertionError(f"SDL shows {self.held()} for {expected}") from error


def check_only_a_gamepad():
    with Pad() as pad:
        assert pad.capabilities(EV_KEY) == set(CODES), pad.capabilities(EV_KEY)
        assert pad.capabilities(EV_ABS) == set(ABS_CODES), pad.capabilities(EV_ABS)
        assert pad.capabilities(0) == {0, EV_KEY, EV_ABS}, pad.capabilities(0)
        if os.path.exists("/run/udev/data"):
            number = os.stat(pad.path).st_rdev
            data = f"/run/udev/data/c{os.major(number)}:{os.minor(number)}"
            wait_for(lambda: os.path.exists(data), "udev")
            with open(data) as file:
                kinds = {line[2:-1] for line in file if line.startswith("E:ID_INPUT")}
            assert kinds == {"ID_INPUT=1", "ID_INPUT_JOYSTICK=1"}, kinds
        # What the desktop takes for its own keyboards and mice.
        if os.geteuid() == 0 and shutil.which("libinput"):
            listed = subprocess.run(["libinput", "list-devices"], capture_output=True, text=True)
            assert listed.returncode == 0 and NAME not in listed.stdout, listed
            others = listed.stdout.count("Device:")
            print(f"libinput leaves it alone, and lists {others} other devices.")


def check_wrong_messages():
    good = message()
    wrong = {
        "too short": good[:-1],
        "too long": good + b"\0",
        "far too long": good * 1000,
        "another version": b"\2" + good[1:],
        "a button that does not exist": message(1 << 14),
        "up and down at once": message(3 << 10),
        "a stick beyond its edge": message(sticks=(0, 0, -32768, 0)),
    }
    for what, sent in wrong.items():
        with Pad() as pad:
            pad.friend.send(message(1))
            assert pad.read() == [(EV_KEY, 0x130, 1)], what
            pad.friend.send(sent)
            assert pad.read() in ([(EV_KEY, 0x130, 0)], GONE), what
            pad.gone()


def check_lets_go():
    """Without news, after 250 ms, and at once when the friend hangs up."""
    everything = message(0b10_0111_1111_1111 & ~(1 << 10), (255, 255), (32767,) * 4)
    waits = []
    for _ in range(5):
        with Pad() as pad:
            pad.friend.send(everything)
            pressed = pad.read()
            start = time.monotonic()
            released = pad.read()
            waits.append(time.monotonic() - start)
            assert [c for _, c, _ in pressed] == [c for _, c, _ in released], (pressed, released)
            assert all(v for _, _, v in pressed) and not any(v for _, _, v in released)
            assert not pad.read(0.5), "it moved again without a message"
            assert pad.path in devices(), "the gamepad must stay, or the game loses its player"
    assert 0.2 < min(waits) and max(waits) < 0.35, waits
    print(f"Without news, it lets go after {max(waits) * 1000:.0f} ms at most.")

    with Pad() as pad:
        pad.friend.send(message(1))
        assert pad.read() == [(EV_KEY, 0x130, 1)]
        pad.friend.close()
        assert pad.read() in ([(EV_KEY, 0x130, 0)], GONE)
        pad.gone()


def check_flood():
    """However many messages arrive, only 500 a second get through."""
    with Pad() as pad:
        pad.friend.setblocking(False)
        sent = seen = 0
        start = time.monotonic()
        while time.monotonic() < start + 3:
            try:
                pad.friend.send(message(sent % 2))
                sent += 1
            except BlockingIOError:
                pass
            seen += len(pad.read(0))
        assert 1000 < seen < 3 * 500 + 40, seen
        print(f"A flood took in {seen / 3:.0f} messages a second.")


def check_one_at_a_time():
    with Pad() as pad:
        second = connect()
        second.settimeout(3)
        try:
            assert second.recv(1) == b""
        except ConnectionResetError:
            pass
        assert len(devices()) == 1
        pad.friend.send(message(1))
        assert pad.read() == [(EV_KEY, 0x130, 1)]


def print_buttons(sdl):
    """Presses each button on its own, and checks that SDL sees that one and no other."""
    print(f"\nSDL {sdl.number()}\n")
    print("| Bit | Button | Linux | SDL |\n| --- | --- | --- | --- |")
    with Pad() as pad:
        wait_for(sdl.open, "SDL to see a gamepad")
        rows = [(i, n, s, message(1 << i)) for i, (n, s) in enumerate(BUTTONS)]
        for i, (name, sdl_name) in enumerate(AXES):
            values = [0] * 6
            values[i] = 255 if i >= 4 else 32767
            rows.append(("", name, sdl_name, message(0, values[4:], values[:4])))
        for bit, name, sdl_name, sent in rows:
            sdl.sees(pad.friend, message(), [])
            while pad.read(0):
                pass
            sdl.sees(pad.friend, sent, [sdl_name])
            kind, code, value = pad.read()[0]
            linux = CODES[code] if kind == EV_KEY else ABS_CODES[code]
            if name in ("Up", "Down", "Left", "Right"):
                linux += f" {value}"
            of = sdl.axis_of if bit == "" else sdl.button_of
            print(f"| {bit} | {name} | `{linux}`, {code:#x} | `{sdl_name}`, {of(sdl_name.encode())} |")
        pad.friend.close()
        # SDL lets go as well when the gamepad disappears in the middle of a press.
        wait_for(lambda: not sdl.held(), "SDL to let go")


def print_delay(sdl, count):
    """From sending a message to the moment that the game has the press."""

    def show(what, delays):
        delays = sorted(d / 1e6 for d in delays)
        print(f"| {what} | {statistics.median(delays):.2f} | "
              f"{delays[int(len(delays) * 0.99)]:.2f} | {delays[-1]:.2f} |")  # fmt: skip

    print(f"\n| {count} presses, in ms | Middle | 99 of 100 | Worst |\n| --- | --- | --- | --- |")
    with Pad() as pad:
        delays = []
        for i in range(count):
            time.sleep(random.uniform(0.004, 0.012))
            start = time.monotonic_ns()
            pad.friend.send(message(1 - i % 2))
            assert pad.read()
            delays.append(time.monotonic_ns() - start)
        show("Until Linux hands it to a waiting program", delays)
    if not sdl:
        return
    with Pad() as pad:
        wait_for(sdl.open, "SDL to see a gamepad")
        a = sdl.button_of(b"a")
        for what, frame in [("Until SDL shows it, asked all the time", 0),
                            ("Until SDL shows it, asked 60 times a second", 1 / 60)]:  # fmt: skip
            pad.friend.send(message())
            time.sleep(0.05)
            sdl.update()
            delays = []
            for i in range(count):
                # At any moment within a frame.
                time.sleep(0.004)
                wait = random.uniform(0, frame)
                start = time.monotonic_ns()
                pad.friend.send(message(1 - i % 2))
                while True:
                    if wait:
                        time.sleep(wait)
                    sdl.update()
                    if sdl.button(sdl.pad, a) == 1 - i % 2:
                        break
                    assert time.monotonic_ns() - start < 1e9, "SDL never saw the press"
                    wait = frame
                delays.append(time.monotonic_ns() - start)
            show(what, delays)


def play():
    with Pad() as pad:
        print(f"The gamepad is {pad.path}. Ctrl+C ends it.")
        try:
            while True:
                turn = time.monotonic() * 2
                x, y = (int(30000 * f(turn)) for f in (math.cos, math.sin))
                pad.friend.send(message(sticks=(x, y, 0, 0)))
                time.sleep(0.02)
        except KeyboardInterrupt:
            pass


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--play", action="store_true")
    parser.add_argument("--sdl", type=int, choices=[0, 2, 3], default=2, help="0 for none")
    parser.add_argument("--count", type=int, default=1000)
    arguments = parser.parse_args()
    if arguments.play:
        return play()
    for check in [check_only_a_gamepad, check_wrong_messages, check_lets_go, check_flood,
                  check_one_at_a_time]:  # fmt: skip
        check()
        print(f"ok: {check.__name__}")
    sdl = Sdl(arguments.sdl) if arguments.sdl else None
    if sdl:
        print_buttons(sdl)
    print_delay(sdl, arguments.count)


if __name__ == "__main__":
    main()
