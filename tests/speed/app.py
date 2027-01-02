"""Measures how heavy the Linux app is, and how fast it starts. README.md says how to run it."""

import argparse
import asyncio
import contextlib
import ctypes
import json
import os
import re
import shutil
import statistics
import subprocess
import sys
import tempfile
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE.parent / "media")]

import server as null9  # noqa: E402

# The version that Null9 ships, as in tests/media/callbench/server.py.
LIVEKIT = (
    "https://github.com/livekit/livekit/releases/download/v1.14.1/"
    "livekit_1.14.1_linux_amd64.tar.gz",
    "29343c0fec9fd0ef87e68fd339eb7aae4b8c9c22217db7b5695bb0290f91eb54",
)
LIVEKIT_PORT = 7895
DISPLAY = ":87"
# Of the other person, so that a shared screen does not show itself.
OTHER_DISPLAY = ":88"
APP_ID = "io.github.sinoffate.null9"
SIZE = (1280, 720)
# The first voice channel in the list, in dots from the corner of the app's picture.
VOICE_CHANNEL = (74, 163)
MUTE = (40, 683)
SHARE = (162, 683)
FIRST_SCREEN = (488, 119)
START_SHARE = (804, 653)
WATCH = (132, 628)
MESSAGES = (650, 300)
# Where the window manager puts the window: in a frame, or without one where the app draws it.
FRAMED, BARE = (5, 29), (0, 0)
# How much lower everything at the top of the window is when the app draws the frame.
OWN_TITLE = 31
# Where the messages are on the screen, in both cases.
AREA = (277, 159, 756, 480)
# A ready-made theme that draws a picture behind the messages, as the app writes it.
NORTHERN_LIGHTS = {
    "null9_theme": 2,
    "name": "Northern lights",
    "colors": {
        "list": "#0D2633", "background": "#08151D", "text": "#E6F5F3", "accent": "#B79CFF",
    },
    "layout": {"side": "left", "spacing": "compact", "corners": "round", "text_size": "medium"},
    "backdrop": {"scene": "aurora", "color": "#2FE6A0"},
}
# How loud the noise in the microphone is.
ROOM = 0.005


class Screen:
    """Looks at the app's window through libX11, fast enough to time a start."""

    class Attributes(ctypes.Structure):
        _fields_ = [
            ("x", ctypes.c_int), ("y", ctypes.c_int), ("width", ctypes.c_int),
            ("height", ctypes.c_int), ("skipped", ctypes.c_char * 72),
            ("map_installed", ctypes.c_int), ("map_state", ctypes.c_int),
            ("rest", ctypes.c_char * 64),
        ]

    class Image(ctypes.Structure):
        _fields_ = [
            ("width", ctypes.c_int), ("height", ctypes.c_int), ("xoffset", ctypes.c_int),
            ("format", ctypes.c_int), ("data", ctypes.c_void_p), ("byte_order", ctypes.c_int),
            ("bitmap_unit", ctypes.c_int), ("bitmap_bit_order", ctypes.c_int),
            ("bitmap_pad", ctypes.c_int), ("depth", ctypes.c_int),
            ("bytes_per_line", ctypes.c_int),
        ]

    def __init__(self):
        x = self.x = ctypes.CDLL("libX11.so.6")
        x.XOpenDisplay.restype = ctypes.c_void_p
        x.XDefaultRootWindow.argtypes = [ctypes.c_void_p]
        x.XDefaultRootWindow.restype = ctypes.c_ulong
        x.XGetImage.restype = ctypes.POINTER(self.Image)
        x.XGetImage.argtypes = [
            ctypes.c_void_p, ctypes.c_ulong, ctypes.c_int, ctypes.c_int, ctypes.c_uint,
            ctypes.c_uint, ctypes.c_ulong, ctypes.c_int,
        ]
        x.XDestroyImage.argtypes = [ctypes.POINTER(self.Image)]
        x.XTranslateCoordinates.argtypes = [
            ctypes.c_void_p, ctypes.c_ulong, ctypes.c_ulong, ctypes.c_int, ctypes.c_int,
            ctypes.c_void_p, ctypes.c_void_p, ctypes.c_void_p,
        ]
        self.display = x.XOpenDisplay(DISPLAY.encode())
        self.root = x.XDefaultRootWindow(self.display)

    def place(self, window):
        """Where the corner of a window is. xdotool counts the frame around it twice."""
        x, y, child = ctypes.c_int(), ctypes.c_int(), ctypes.c_ulong()
        self.x.XTranslateCoordinates(
            self.display, window, self.root, 0, 0,
            ctypes.byref(x), ctypes.byref(y), ctypes.byref(child),
        )
        return x.value, y.value

    def picture(self):
        """Where the messages are. The box below them blinks, and people come and go beside them."""
        found = self.x.XGetImage(self.display, self.root, *AREA, 0xFFFFFF, 2)
        image = found.contents
        data = ctypes.string_at(image.data, image.bytes_per_line * image.height)
        self.x.XDestroyImage(found)
        return data

    def count_pictures(self, until):
        """How many different pictures the app shows in a second."""
        began, last, count = time.perf_counter(), self.picture(), 0
        while (now := time.perf_counter()) < until:
            picture = self.picture()
            count += picture != last
            last = picture
            time.sleep(0.004)
        return round(count / (now - began), 1)


def run(*command, display=DISPLAY, **options):
    return subprocess.run(
        command, check=True, capture_output=True, text=True,
        env={**os.environ, "DISPLAY": display}, **options,
    ).stdout


class App:
    # How much lower everything at the top of the window is, as OWN_TITLE. Known after a start.
    title = 0

    def __init__(self, folder, program, person, me, cores, pulse, noise, display):
        self.display = display
        self.folder, self.program, self.cores, self.pulse = folder, program, cores, pulse
        self.runs = 0
        self.settings = folder / "data" / APP_ID / "settings.json"
        self.settings.parent.mkdir(parents=True)
        self.settings.write_text(
            json.dumps({"choices": {
                "updates.checkAtStart": False, "voice": json.dumps({"noise": noise}),
            }}),
            encoding="utf-8",
        )
        account = {key: me[key] for key in ("id", "username", "display_name", "is_admin")}
        session = json.dumps({
            "address": f"http://127.0.0.1:{person.port}",
            "token": person.token, "account": account,
        })
        (folder / "secrets.json").write_text(json.dumps({"session": session}), encoding="utf-8")

    def use_theme(self, theme):
        """Only while the app is not running."""
        settings = json.loads(self.settings.read_text(encoding="utf-8"))
        settings["look"] = theme
        self.settings.write_text(json.dumps(settings), encoding="utf-8")

    async def prepare(self):
        """Starts everything around the app, which waits for `go`."""
        for name in ("ready", "go"):
            (self.folder / name).unlink(missing_ok=True)
        shutil.rmtree(self.folder / "data/keyrings", ignore_errors=True)
        with open(self.folder / "log", "w", encoding="utf-8") as log:
            self.shell = subprocess.Popen(
                [
                    "dbus-run-session", "--", str(HERE / "session.sh"), str(self.folder),
                    self.program,
                ],
                stdout=log, stderr=log,
                env={
                    **os.environ, "DISPLAY": self.display, "SPEED_CORES": self.cores,
                    "PULSE_SERVER": self.pulse,
                },
            )
        for _ in range(500):
            if (self.folder / "ready").exists():
                return
            await asyncio.sleep(0.02)
        raise RuntimeError((self.folder / "log").read_text())

    def _find(self):
        """The app replaces the shell that starts it, below dbus-run-session."""
        name = Path(self.program).name
        for child in run("ps", "-o", "pid=,comm=", "--ppid", str(self.shell.pid)).splitlines():
            pid, comm = child.split(None, 1)
            if comm == name:
                return int(pid)
        return None

    def go(self):
        (self.folder / "go").touch()
        self.began = time.perf_counter()

    async def running(self):
        for _ in range(500):
            if pid := self._find():
                self.pid = pid
                windows = await asyncio.to_thread(
                    run, "xdotool", "search", "--all", "--onlyvisible", "--sync",
                    "--pid", str(pid), "--name", "Null9", timeout=20, display=self.display,
                )
                self.window = windows.split()[-1]
                return
            await asyncio.sleep(0.02)
        raise RuntimeError((self.folder / "log").read_text())

    def click(self, place, button=1, times=1):
        run("xdotool", "mousemove", "--window", self.window, *map(str, place),
            "click", "--repeat", str(times), "--delay", "30", str(button), display=self.display)

    def raise_window(self):
        run("xdotool", "windowactivate", "--sync", self.window, display=self.display)

    async def stop(self):
        with contextlib.suppress(ProcessLookupError):
            os.kill(self.pid, 9)
        self.shell.wait(10)

    def cpu(self):
        # Also of threads that have ended. It counts in steps of 10 ms.
        fields = Path(f"/proc/{self.pid}/stat").read_text().rpartition(")")[2].split()
        return (int(fields[11]) + int(fields[12])) / os.sysconf("SC_CLK_TCK")

    def memory(self):
        rollup = Path(f"/proc/{self.pid}/smaps_rollup").read_text()

        def read(name):
            return int(re.search(rf"^{name}:\s+(\d+) kB", rollup, re.M)[1]) / 1024

        return {
            "memory_mb": round(read("Rss"), 1),
            # What nothing else could use, and the system can't just load from disk again.
            "own_memory_mb": round(read("Anonymous"), 1),
        }

    def threads(self):
        found = {}
        for task in Path(f"/proc/{self.pid}/task").iterdir():
            with contextlib.suppress(OSError):
                name = (task / "comm").read_text().strip()
                found[task.name] = name, int((task / "schedstat").read_text().split()[0]) / 1e9
        return found

    async def watch(self, seconds, work=None):
        await asyncio.sleep(2)
        before = self.threads()
        began, used = time.perf_counter(), self.cpu()
        if work:
            await work(began + seconds)
        await asyncio.sleep(max(0, began + seconds - time.perf_counter()))
        elapsed = time.perf_counter() - began
        used = self.cpu() - used
        busiest = {}
        after = self.threads()
        for key, (name, seconds_used) in after.items():
            share = 100 * (seconds_used - before.get(key, (name, 0))[1]) / elapsed
            busiest[name] = busiest.get(name, 0) + share
        order = sorted(busiest.items(), key=lambda one: -one[1])
        return {
            "cpu_percent_of_a_core": round(100 * used / elapsed, 1),
            **self.memory(), "threads": len(after),
            "busiest_threads": [f"{name}: {share:.1f}" for name, share in order[:8]],
        }


async def time_start(app, screen):
    """Until the first picture, and until the last change: then the messages are there."""
    await app.prepare()
    before = last = await asyncio.to_thread(screen.picture)
    app.go()
    first = changed = None
    while True:
        picture = await asyncio.to_thread(screen.picture)
        now = time.perf_counter()
        if picture != last:
            last, changed = picture, now
            if first is None and picture != before:
                first = now
        if changed and now - changed > 1.5:
            break
        if now - app.began > 30:
            raise RuntimeError("The app shows nothing")
        await asyncio.sleep(0.005)
    await app.running()
    if (place := screen.place(int(app.window))) not in (FRAMED, BARE):
        raise RuntimeError(f"The window is at {place}, so the wrong part of the screen was timed")
    type(app).title = OWN_TITLE if place == BARE else 0
    return first - app.began, changed - app.began


@contextlib.contextmanager
def playing(source, display, title):
    """A window that shows a test film."""
    film = subprocess.Popen(
        ["ffplay", "-loglevel", "quiet", "-noborder", "-an", "-window_title", title,
         "-f", "lavfi", "-i", source],
        env={**os.environ, "DISPLAY": display},
    )
    try:
        yield
    finally:
        film.kill()
        film.wait()


@contextlib.asynccontextmanager
async def programs(folder):
    """An empty screen, a sound system without devices, and LiveKit."""
    from callbench import downloads

    started = []

    def start(*command, **environment):
        process = subprocess.Popen(
            command, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
            env={**os.environ, "DISPLAY": DISPLAY, **environment},
        )
        started.append(process)

    try:
        archive = downloads.fetch(*LIVEKIT)
        run("tar", "-xzf", str(archive), "-C", str(folder), "livekit-server")
        for display in (DISPLAY, OTHER_DISPLAY):
            start("Xvfb", display, "-screen", "0", "1920x1080x24")
        await asyncio.sleep(1)
        for display in (DISPLAY, OTHER_DISPLAY):
            # Unlike some others, it tells the app when its window loses the focus.
            start("xfwm4", "--compositor=off", DISPLAY=display)
        pulse = f"unix:{folder}/sound"
        start(
            "pulseaudio", "-n", "--exit-idle-time=-1", "--daemonize=no",
            "-L", f"module-native-protocol-unix socket={folder}/sound auth-anonymous=1",
            "-L", "module-null-sink sink_name=speakers",
            "-L", "module-null-sink sink_name=voice",
            "-L", "module-remap-source master=voice.monitor source_name=microphone",
            XDG_RUNTIME_DIR=str(folder), HOME=str(folder),
        )
        start(
            str(folder / "livekit-server"), "--dev", "--bind", "127.0.0.1",
            "--keys", f"test-key: {null9.CALL_SECRET}", "--port", str(LIVEKIT_PORT),
            "--rtc.tcp_port", str(LIVEKIT_PORT + 1), "--udp-port", str(LIVEKIT_PORT + 2),
        )
        await asyncio.sleep(1.5)
        run("pactl", "-s", pulse, "set-default-sink", "speakers")
        run("pactl", "-s", pulse, "set-default-source", "microphone")
        # A quiet room, at about -60 dB. Noise removal has less to do when it hears exact silence.
        run("ffmpeg", "-loglevel", "error", "-f", "lavfi", "-i",
            f"anoisesrc=color=pink:seed=9:sample_rate=48000:amplitude={ROOM}:duration=600",
            "-ac", "1", "-f", "s16le", str(folder / "room"))
        start("pacat", "-s", pulse, "--device=voice", "--rate=48000", "--channels=1",
              "--format=s16le", str(folder / "room"))
        yield pulse
    finally:
        for process in reversed(started):
            process.kill()
            process.wait()


async def measure(options):
    database = null9.Database(options.database)
    database.run(f"DROP DATABASE IF EXISTS {null9.DATABASE} WITH (FORCE)")
    database.run(f"CREATE DATABASE {null9.DATABASE}")
    result = {}
    with tempfile.TemporaryDirectory(prefix="null9-speed-", ignore_cleanup_errors=True) as name:
        folder = Path(name)
        async with programs(folder) as pulse:
            server = null9.Null9(
                str(Path(options.server).resolve()), options.database, LIVEKIT_PORT,
                folder / "files", options.other_cores,
            )
            server.environment["LIVEKIT_PUBLIC_URL"] = f"ws://127.0.0.1:{LIVEKIT_PORT}"
            (folder / "files").mkdir()
            server_id, people, text, voice = await null9.fill(server, database)
            await server.start()
            try:
                for person in people:
                    person.streams = None
                program = str(Path(options.app).resolve())
                apps = []
                places = ((options.cores, DISPLAY), (options.other_cores, OTHER_DISPLAY))
                for number, (cores, display) in enumerate(places):
                    own = folder / f"app{number}"
                    own.mkdir()
                    me = await people[number].ask("GET", "/me")
                    apps.append(App(
                        own, program, people[number], me, cores, pulse, options.noise, display
                    ))
                await scenes(options, result, apps, people, text, voice)
            finally:
                server.stop()
    database.run(f"DROP DATABASE {null9.DATABASE} WITH (FORCE)")
    return result


async def join(app, live, voice, people):
    """Clicks on the voice channel until the server says that so many are in its call."""
    for _ in range(5):
        app.raise_window()
        await asyncio.sleep(0.5)
        app.click((VOICE_CHANNEL[0], VOICE_CHANNEL[1] + app.title))
        for _ in range(16):
            await asyncio.sleep(0.25)
            if len((live.presence or {}).get("calls", {}).get(voice, {})) == people:
                return
    raise RuntimeError("The app did not join the call")


async def scenes(options, result, apps, people, text, voice):
    app, other = apps
    screen = Screen()
    seconds = options.seconds
    starts = []
    for number in range(options.starts):
        starts.append(await time_start(app, screen))
        if number < options.starts - 1:
            await app.stop()
    result["first_picture_ms"] = [round(first * 1000) for first, _ in starts]
    result["messages_shown_ms"] = [round(last * 1000) for _, last in starts]
    result["start"] = {
        "first_picture_ms": round(statistics.median(s[0] for s in starts) * 1000),
        "messages_shown_ms": round(statistics.median(s[1] for s in starts) * 1000),
    }
    if options.pictures:
        run("import", "-window", "root", f"{options.pictures}/home.png")
    found = result["scenes"] = {}
    try:
        # Until the start is over, and the cursor rests in versions where it does.
        await asyncio.sleep(16)
        found["open, nothing happens"] = await app.watch(seconds)
        with playing("color=black:size=320x240:rate=1", DISPLAY, "Other window"):
            other_window = run(
                "xdotool", "search", "--onlyvisible", "--sync", "--name", "Other window"
            ).split()[-1]
            run("xdotool", "windowmove", other_window, "0", "0")
            run("xdotool", "windowactivate", "--sync", other_window)
            found["open, another window has the focus"] = await app.watch(seconds)
        run("xdotool", "windowminimize", app.window)
        found["minimized"] = await app.watch(seconds)
        run("xdotool", "windowactivate", app.window)

        lives = await null9.connect(people[2:12])

        async def chatting(until):
            await null9.chat(lives, text[0], until)

        found["5 messages a second arrive"] = await app.watch(seconds, chatting)

        async def scrolling(until):
            up = True
            while time.perf_counter() < until:
                await asyncio.to_thread(app.click, MESSAGES, 4 if up else 5, 20)
                up = not up

        found["scrolling through messages"] = await app.watch(seconds, scrolling)

        await other.prepare()
        other.go()
        await other.running()
        await asyncio.sleep(3)
        for number, one in enumerate((other, app), 1):
            await join(one, lives[0], voice, number)
        # Noise removal needs a while to get used to the room.
        await asyncio.sleep(25)
        if options.pictures:
            run("import", "-window", "root", f"{options.pictures}/call.png")
        found["quiet call of two"] = await app.watch(seconds)
        run("xdotool", "windowminimize", app.window)
        found["quiet call of two, minimized"] = await app.watch(seconds)
        app.raise_window()
        await asyncio.sleep(0.5)
        app.click(MUTE)
        await asyncio.sleep(1.5)
        if options.pictures:
            run("import", "-window", "root", f"{options.pictures}/muted.png")
        run("xdotool", "windowminimize", app.window)
        found["muted in a call of two, minimized"] = await app.watch(seconds)
        app.raise_window()

        other.click(SHARE)
        await asyncio.sleep(2)
        other.click((FIRST_SCREEN[0], FIRST_SCREEN[1] + other.title))
        await asyncio.sleep(0.5)
        other.click(START_SHARE)
        await asyncio.sleep(3)
        # Every picture of it differs from the one before.
        with playing("testsrc2=size=1920x1080:rate=30", OTHER_DISPLAY, "Film"):
            app.click(WATCH)
            await asyncio.sleep(4)

            async def looking(until):
                shown.append(await asyncio.to_thread(screen.count_pictures, until))

            shown = []
            found["watching a shared screen"] = await app.watch(seconds, looking)
            found["watching a shared screen"]["pictures_a_second"] = shown[0]
            if options.pictures:
                run("import", "-window", "root", f"{options.pictures}/watching.png")
            if shown[0] < 2:
                raise RuntimeError("The shared screen does not move")

        for one in apps:
            await one.stop()
        app.use_theme(NORTHERN_LIGHTS)
        await time_start(app, screen)
        await asyncio.sleep(3)
        found["5 messages a second, theme with a scene"] = await app.watch(seconds, chatting)
        if options.pictures:
            run("import", "-window", "root", f"{options.pictures}/theme.png")
        for live in lives:
            await live.close()
    finally:
        for one in apps:
            if hasattr(one, "pid"):
                await one.stop()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("app", help="the null9 program from the unpacked Linux download")
    parser.add_argument("--server", required=True, help="the null9-server to connect to")
    parser.add_argument("--database", required=True, help="address of a PostgreSQL for tests only")
    parser.add_argument("--seconds", type=float, default=6, help="how long to watch each scene")
    parser.add_argument("--starts", type=int, default=5, help="how often to time the start")
    parser.add_argument("--cores", default="0,1", help="the processor cores for the app")
    parser.add_argument("--other-cores", default="2,3", help="the cores for the server and others")
    parser.add_argument("--noise", default="strong", help="how the app takes out noise")
    parser.add_argument("--pictures", help="save pictures of the screen in this folder")
    parser.add_argument("--out", help="also write the result to this file")
    options = parser.parse_args()
    text = json.dumps(asyncio.run(measure(options)), indent=1)
    if options.out:
        Path(options.out).write_text(text + "\n", encoding="utf-8")
    print(text)


if __name__ == "__main__":
    main()
