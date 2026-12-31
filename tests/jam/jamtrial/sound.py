"""A sound system without a sound card: PipeWire with a made-up microphone and speaker."""

import contextlib
import json
import os
import subprocess
import tempfile
import time
from pathlib import Path

import numpy as np

from callbench import analysis

RATE = 48000
PROGRAM = Path(__file__).resolve().parent.parent / "build/jam"
MICROPHONE, SPEAKER = "jam_microphone", "jam_speaker"
LEAD_SECONDS = 1.0  # Silence before and after the sound.


def real_time(level):
    """Goes before a command that must not wait for other programs. Needs root."""
    return ["chrt", "-f", str(level)]


def with_jack(*command):
    return ["pw-jack", *command]


@contextlib.contextmanager
def system(block=None):
    """Runs a sound system. `block` is how many samples it handles at once, or None to let it choose."""
    with tempfile.TemporaryDirectory(prefix="jam-") as folder:
        env = {
            **os.environ,
            "XDG_RUNTIME_DIR": folder, "PIPEWIRE_RUNTIME_DIR": folder,
            "PULSE_SERVER": f"unix:{folder}/pulse/native", "XDG_CONFIG_HOME": folder,
            "XDG_STATE_HOME": folder,
        }
        with contextlib.ExitStack() as stack, open(Path(folder, "log"), "w", encoding="utf-8") as log:
            def start(*command):
                process = subprocess.Popen(command, env=env, stdout=log, stderr=log)
                stack.callback(_stop, process)

            bus = subprocess.run(
                ["dbus-daemon", "--session", "--fork", "--print-address=1", "--print-pid=1"],
                capture_output=True, text=True, check=True, env=env,
            ).stdout.split()
            stack.callback(os.kill, int(bus[1]), 15)
            env["DBUS_SESSION_BUS_ADDRESS"] = bus[0]
            start("pipewire")
            _until(lambda: Path(folder, "pipewire-0").exists())
            # A machine that nobody is signed in to has no logind, and needs none here.
            settings = Path(folder, "wireplumber/bluetooth.lua.d/51-no-logind.lua")
            settings.parent.mkdir(parents=True)
            settings.write_text('bluez_monitor.properties["with-logind"] = false\n', encoding="utf-8")
            start("wireplumber")
            start("pipewire-pulse")
            _until(lambda: _asks(env, "pactl", "info"))
            for name, kind in ((MICROPHONE, "Audio/Source/Virtual"), (SPEAKER, "Audio/Sink")):
                _run(env, "pactl", "load-module", "module-null-sink", f"media.class={kind}",
                     f"sink_name={name}", "rate=48000", "channel_map=front-left,front-right",
                     # One clock for both. Otherwise the speaker's time jumps when the recorder joins.
                     'sink_properties="node.group=jam node.always-process=true"')
            _until(lambda: _asks(env, "pactl", "set-default-source", MICROPHONE))
            _until(lambda: _asks(env, "pactl", "set-default-sink", SPEAKER))
            if block:
                _run(env, "pw-metadata", "-n", "settings", "0", "clock.force-quantum", str(block))
            time.sleep(0.5)
            yield env


def through(env, sound, play_to=MICROPHONE, listen_to=SPEAKER):
    """Plays stereo sound into the microphone and records the speaker. Returns it and the block size."""
    lead = np.zeros((int(LEAD_SECONDS * RATE), 2))
    padded = np.concatenate([lead, sound, lead]).astype(np.float32)
    with tempfile.TemporaryDirectory(prefix="jam-") as folder:
        sent, heard = Path(folder, "in"), Path(folder, "out")
        padded.tofile(sent)
        done = subprocess.run(
            [*real_time(70), *with_jack(PROGRAM, "measure", sent, heard, play_to, listen_to)],
            env={**env, "PIPEWIRE_LATENCY": "8192/48000"}, capture_output=True, text=True, check=False,
        )
        if done.returncode:
            raise RuntimeError(done.stderr)
        got = np.fromfile(heard, dtype=np.float32).reshape(-1, 2).astype(np.float64)
    return padded.astype(np.float64), got, json.loads(done.stdout)


def delay_ms(sent, heard):
    found = analysis.delays_ms(sent.mean(axis=1), heard.mean(axis=1), RATE)
    return analysis.summary(found)


def _until(ready, seconds=10):
    end = time.monotonic() + seconds
    while not ready():
        if time.monotonic() > end:
            raise RuntimeError("The sound system did not start")
        time.sleep(0.05)


def _asks(env, *command):
    return subprocess.run(command, env=env, capture_output=True, check=False).returncode == 0


def _run(env, *command):
    subprocess.run(command, env=env, capture_output=True, check=True)


def _stop(process):
    process.terminate()
    try:
        process.wait(5)
    except subprocess.TimeoutExpired:
        process.kill()
        process.wait()
