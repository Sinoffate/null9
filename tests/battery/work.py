"""Measures how much work a long call is for a phone, on an emulator.

An emulator has no battery worth the name. But it counts what empties one: work of the processor,
how often a thread wakes up, packets, and pictures drawn that nobody sees."""

import argparse
import array
import contextlib
import http.server
import json
import os
import queue
import random
import statistics
import subprocess
import sys
import tempfile
import threading
import time
import wave
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE.parent / "networks"), str(HERE.parent / "media")]

import moves  # noqa: E402
from callbench import downloads  # noqa: E402
from systems import Phone, environment_for, run  # noqa: E402

import load  # noqa: E402
from microphone import Microphone  # noqa: E402

APP = "io.github.sinoffate.null9"

# What each scene needs. The others talk in every call, or nobody would stay in it for long.
SCENES = {
    "not in a call": {},
    "muted, nobody talks": {"call": True},
    "muted": {"call": True, "heard": True},
    "talking": {"call": True, "heard": True, "talks": True},
    "muted, with a stream": {"call": True, "heard": True, "stream": True},
    "talking, with a stream": {"call": True, "heard": True, "talks": True, "stream": True},
    "muted, screen on": {"call": True, "heard": True, "screen": True},
    "muted, with a stream, screen on":
        {"call": True, "heard": True, "stream": True, "screen": True},
}


class Program:
    """One copy of battery.dart. It asks for its next order and waits until there is one."""

    def __init__(self, name, port, plan):
        self.name = name
        self._orders, self._answers = queue.Queue(), queue.Queue()
        program = self

        class Door(http.server.BaseHTTPRequestHandler):
            def do_POST(self):
                said = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
                if said == "plan":
                    order = plan
                else:
                    program._answers.put(said)
                    order = program._orders.get()
                body = json.dumps(order).encode()
                self.send_response(200)
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)

            def log_message(self, *_):
                pass

        self.server = http.server.ThreadingHTTPServer(("127.0.0.1", port), Door)
        self.server.daemon_threads = True
        threading.Thread(target=self.server.serve_forever, daemon=True).start()

    def begins(self, seconds=120):
        self._take("start", seconds)

    def tell(self, do, seconds=60, **more):
        self._orders.put({"do": do, **more})
        return self._take(do, seconds)

    def _take(self, what, seconds):
        try:
            answer = self._answers.get(timeout=seconds)
        except queue.Empty:
            raise RuntimeError(f"{self.name} did not answer to: {what}") from None
        if answer == "ready":
            return None
        if "problem" in answer:
            raise RuntimeError(f"{self.name}, {what}: {answer['problem']}")
        return answer["done"]


class Device:
    """The phone, over adb."""

    def shell(self, command):
        return run("adb", "shell", command)

    def start(self, port):
        run("adb", "root", check=False)
        run("adb", "wait-for-device")
        run("adb", "reverse", f"tcp:{port}", f"tcp:{port}")
        for right in ("RECORD_AUDIO", "POST_NOTIFICATIONS"):
            self.shell(f"pm grant {APP} android.permission.{right}")
        # As on a phone in a pocket. With a charger, Android never begins to save.
        self.shell("dumpsys battery unplug")
        self.shell("input keyevent WAKEUP; wm dismiss-keyguard")
        self.shell(f"am force-stop {APP}")
        self.shell(f"monkey -p {APP} -c android.intent.category.LAUNCHER 1")

    def screen(self, on):
        self.shell(f"input keyevent {'WAKEUP' if on else 'SLEEP'}")
        if on:
            self.shell("wm dismiss-keyguard")
        wanted = "Awake" if on else "(Asleep|Dozing)"
        for _ in range(50):
            if self.shell(f"dumpsys power | grep -E 'mWakefulness={wanted}' || true").strip():
                return
            time.sleep(0.1)
        raise RuntimeError(f"The screen does not turn {'on' if on else 'off'}")

    def number(self):
        return int(self.shell(f"pidof {APP}"))

    def read(self):
        return load.read(self.shell(load.SCRIPT.replace("APP", APP)))

    def picture(self, file):
        file.write_bytes(subprocess.run(
            ["adb", "exec-out", "screencap", "-p"], capture_output=True, check=True).stdout)


def words():
    """Speech for the phone's microphone, and the noise of a quiet room at about -60 dB."""
    with wave.open(str(downloads.fetch(*moves.SPEECH))) as file:
        channels, sound = file.getnchannels(), file.readframes(file.getnframes())
    # Backwards, because the app would take the words of the other person for an echo.
    samples = array.array("h", sound)[::channels][::-1]
    noise = random.Random(1)
    room = array.array("h", (round(noise.gauss(0, 33)) for _ in range(48000 * 5)))
    return samples.tobytes(), room.tobytes()


class Stage:
    """Changes only what differs between two scenes."""

    def __init__(self, phone, other, device, microphone, people, stream):
        self.phone, self.other, self.device = phone, other, device
        self.microphone, self.people, self.stream = microphone, people, stream
        self.now = {}

    def set(self, scene):
        before = self.now
        # Android gives the microphone only to an app that is in front when it asks.
        self.device.screen(True)
        time.sleep(1)
        if before.get("stream") and not scene.get("stream"):
            self.phone.tell("unwatch")
        if before.get("call") and not scene.get("call"):
            self.phone.tell("leave")
        if scene.get("call") and not before.get("call"):
            self.phone.tell("join")
        self.other.tell("unmute" if scene.get("heard") else "mute")
        if scene.get("call"):
            self.phone.tell("unmute" if scene.get("talks") else "mute")
        if scene.get("stream") and not before.get("stream"):
            self.phone.tell("watch", stream=self.stream, talker=self.people["talker"])
        self.microphone.talks = bool(scene.get("talks"))
        self.now = scene
        time.sleep(3)

    def measure(self, scene, seconds, settle, picture=None):
        self.set(scene)
        if picture:
            self.device.picture(picture)
        if not scene.get("screen"):
            self.device.screen(False)
        time.sleep(settle)
        number = self.device.number()
        said, read = self.phone.tell("count"), self.device.read()
        time.sleep(seconds)
        # In the other order, so that asking the app is not in the numbers of the phone.
        read_after, said_after = self.device.read(), self.phone.tell("count")
        passed = read_after["seconds"] - read["seconds"]
        check(scene, said_after["state"])
        return {
            **load.between(read, read_after, number),
            **{what: (said_after[what] - said[what]) / passed for what in
               ("frames", "pictures", "voice packets heard", "voice packets sent")},
            "state": said_after["state"],
        }


def check(scene, state):
    """A number is worth nothing if the phone did something else."""
    call = bool(scene.get("call"))
    wanted = {
        "private": call,
        "muted": call and not scene.get("talks"),
        "watching": "watching" if scene.get("stream") else None,
    }
    wrong = {what: state[what] for what, value in wanted.items()
             if what in state and state[what] != value and (what != "muted" or call)}
    if wrong:
        raise RuntimeError(f"The phone was not in the scene: {state}")


def middle(results, what):
    return statistics.median(one[what] for one in results)


def show(results):
    print("\nIn each second, the middle of all rounds:\n")
    columns = ("app ms", "other ms", "wakes", "packets in", "packets out", "bytes in",
               "bytes out", "frames", "pictures", "voice packets sent")
    print("| Scene | " + " | ".join(columns) + " |\n|" + " --- |" * (len(columns) + 1))
    for name, rounds in results.items():
        print(f"| {name} | " + " | ".join(f"{middle(rounds, one):.1f}" for one in columns) + " |")
    for what, title in (("threads", "Threads of the app"), ("others", "Other programs")):
        print(f"\n{title}, ms of work in each second:")
        for name, rounds in results.items():
            names = {one for each in rounds for one in each[what]}
            work = {one: statistics.median(each[what].get(one, 0) for each in rounds)
                    for one in names}
            best = sorted(work.items(), key=lambda one: -one[1])[:12]
            print(f"  {name}: " + ", ".join(f"{one} {ms:.1f}" for one, ms in best if ms >= 0.5))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("program", type=Path, help="battery.dart, built for this computer")
    parser.add_argument("null9_server", type=Path)
    parser.add_argument("--phone", metavar="ADDRESS", required=True,
                        help="the address at which the phone reaches this computer")
    parser.add_argument("--rounds", type=int, default=3)
    parser.add_argument("--seconds", type=int, default=60, help="how long to count in each scene")
    parser.add_argument("--settle", type=int, default=15, help="how long to wait before that")
    parser.add_argument("--scene", action="append", choices=SCENES, help="only this one")
    parser.add_argument("--size", default="1280x720", help="of the stream")
    parser.add_argument("--kbps", type=int, default=2500, help="of the stream, at most")
    parser.add_argument("--save", type=Path, help="a folder for everything that was measured")
    options = parser.parse_args()
    scenes = {name: SCENES[name] for name in options.scene or SCENES}
    width, height = map(int, options.size.split("x"))
    if options.save:
        options.save.mkdir(parents=True, exist_ok=True)
    results = {name: [] for name in scenes}
    with tempfile.TemporaryDirectory(prefix="null9-battery-") as name:
        folder = Path(name)
        with contextlib.ExitStack() as ends:
            ends.enter_context(moves.voices())
            # Only for its address. Nothing is moved here.
            plan, password = ends.enter_context(
                moves.servers(folder, Phone(options.phone), options.null9_server))
            other = Program("the other one", 9101, {**plan, "server": "http://127.0.0.1:8080"})
            process = subprocess.Popen(
                ["xvfb-run", "-a", "-s", f"-screen 0 {options.size}x24", options.program],
                env={**environment_for(folder, "stays"), "NULL9_PASSWORD": password,
                     "NULL9_SERVER": "127.0.0.1:8080", "NULL9_BATTERY_PORT": "9101"},
                start_new_session=True)
            ends.callback(lambda: os.killpg(process.pid, 15))
            other.begins()
            people = other.tell("people")
            needs_stream = any(one.get("stream") for one in scenes.values())
            stream = other.tell("stream", width=width, height=height,
                                kbps=options.kbps) if needs_stream else None
            microphone = Microphone(*words())
            phone = Program("the phone", 9100, {**plan, **people})
            device = Device()
            device.start(9100)
            ends.callback(lambda: run("adb", "shell", "dumpsys battery reset", check=False))
            phone.begins()
            stage = Stage(phone, other, device, microphone, people, stream)
            for number in range(options.rounds):
                # Backwards every other time, so that a slow change hits all alike.
                order = list(scenes.items())
                for name, scene in order[::-1] if number % 2 else order:
                    picture = options.save / f"{name}.png" if options.save and not number else None
                    result = stage.measure(scene, options.seconds, options.settle, picture)
                    if microphone.problem:
                        raise RuntimeError(f"The microphone: {microphone.problem}")
                    results[name].append(result)
                    print(json.dumps({"round": number + 1, "scene": name, **{
                        what: value for what, value in result.items()
                        if what not in ("threads", "others")}}), flush=True)
                    if options.save:
                        (options.save / "work.json").write_text(json.dumps(results))
    show(results)


if __name__ == "__main__":
    main()
