"""Lets one voice read every line in a new process that can't reach the network."""

import json
import re
import socket
import statistics
import subprocess
import sys
import time
import wave
from pathlib import Path

import numpy as np

from .engines import ENGINES, Program, read_wav

TEN_WORDS = "Watch the door on the left, I will go right."
PLAIN = (
    TEN_WORDS,
    "Sorry, my microphone is broken, so I am typing today.",
    "Can someone heal me before we open the next room?",
    "I have to leave in ten minutes, dinner is almost ready.",
    "That was the best round we have played all week!",
    "Who wants to start a new map after this one?",
)
CHAT = (
    "gg, that was close",
    "brb 5 mins",
    "Anyone up for Minecraft or Valorant tonight?",
    "There are 23 zombies near the respawn point",
    "Healing the paladin, don't aggro the boss",
    "Meet me in Null9 after the raid",
)


def network_works():
    try:
        socket.create_connection(("github.com", 443), timeout=3).close()
    except OSError:
        return False
    return True


def peak_memory(program):
    """The most memory that this process used, or the program that it started, in MB."""
    if sys.platform == "win32":
        import psutil

        return psutil.Process().memory_info().peak_wset / 1e6
    import resource

    who = resource.RUSAGE_CHILDREN if program else resource.RUSAGE_SELF
    return resource.getrusage(who).ru_maxrss * 1024 / 1e6


def save(path, samples, rate):
    with wave.open(str(path), "wb") as file:
        file.setnchannels(1)
        file.setsampwidth(2)
        file.setframerate(rate)
        file.writeframes((np.clip(samples, -1, 1) * 32767).astype("<i2").tobytes())


def read_all(name, folder):
    """Runs in the new process. Prints the result, and keeps the sound in `folder`."""
    if network_works():
        raise SystemExit("the network is not cut off")
    started = time.perf_counter()
    engine = ENGINES[name]()
    samples, _ = engine.say(TEN_WORDS)
    first = time.perf_counter() - started
    times = []
    for _ in range(5):
        started = time.perf_counter()
        samples, rate = engine.say(TEN_WORDS)
        times.append(time.perf_counter() - started)
    result = {
        "first": first,
        "ready": statistics.median(times),
        "length": len(samples) / rate,
        "rate": rate,
        "memory": peak_memory(isinstance(engine, Program)),
    }
    for number, line in enumerate(PLAIN + CHAT):
        save(Path(folder) / f"{name}-{number:02}.wav", *engine.say(line))
    if name == "windows":
        result["voices"] = engine.voices()
    print(json.dumps(result))


def closed_off(arguments, text=None):
    """Runs this tool again as a new process that can't reach the network."""
    command = [sys.executable, "-m", "voicebench", *arguments]
    if sys.platform != "win32":
        # A network of its own with nothing in it. On Windows, the firewall has to do it.
        command = ["unshare", "--map-root-user", "--net", *command]
    done = subprocess.run(command, input=text, capture_output=True, encoding="utf-8", timeout=150)
    if done.returncode:
        raise RuntimeError(f"{' '.join(arguments)}: {done.stderr.strip()[-2000:]}")
    return done.stdout


def measure(name, folder):
    return json.loads(closed_off(["--read-all", name, "--save", str(folder)]).splitlines()[-1])


def read_line(name, folder):
    """Runs in the new process. Reads out the line that comes in through the pipe."""
    if network_works():
        raise SystemExit("the network is not cut off")
    text = sys.stdin.buffer.read().decode()
    save(Path(folder) / f"{name}-line.wav", *ENGINES[name]().say(text))


# Different ways to write the same words, which are not mistakes of the voice.
SAME = {
    "5": "five", "10": "ten", "23": "twenty three", "mins": "minutes", "min": "minutes",
    "g g": "gg", "b r b": "brb", "null nine": "null9", "null 9": "null9", "re spawn": "respawn",
    "mine craft": "minecraft", "i'm": "i am",
}


def words(text):
    text = " ".join(re.findall(r"[a-z0-9']+", text.lower().replace("’", "'")))
    for said, meant in SAME.items():
        text = re.sub(rf"\b{said}\b", meant, text)
    return text.split()


def mistakes(expected, heard):
    """How many words have to be changed, added or removed."""
    expected, heard = words(expected), words(heard)
    row = list(range(len(heard) + 1))
    for at, word in enumerate(expected, 1):
        last, row[0] = row[0], at
        for other, second in enumerate(heard, 1):
            last, row[other] = row[other], min(
                row[other] + 1, row[other - 1] + 1, last + (word != second)
            )
    return row[-1]


def understand(names, folder):
    """What Whisper hears in the saved sound, as mistakes in plain lines and in chat lines."""
    import sherpa_onnx

    from . import files

    files.fetch("whisper")
    ears = sherpa_onnx.OfflineRecognizer.from_whisper(
        encoder=files.find("whisper", "small.en-encoder.int8.onnx"),
        decoder=files.find("whisper", "small.en-decoder.int8.onnx"),
        tokens=files.find("whisper", "small.en-tokens.txt"),
        num_threads=4,
    )
    results = {}
    for name in names:
        heard = []
        for number, line in enumerate(PLAIN + CHAT):
            samples, rate = read_wav((Path(folder) / f"{name}-{number:02}.wav").read_bytes())
            stream = ears.create_stream()
            stream.accept_waveform(rate, np.concatenate([samples, np.zeros(rate, np.float32)]))
            ears.decode_stream(stream)
            heard.append((line, stream.result.text.strip()))
        results[name] = heard
    return results


def share(pairs):
    """The part of the words that was heard wrong."""
    return sum(mistakes(*pair) for pair in pairs) / sum(len(words(pair[0])) for pair in pairs)
