"""The noise suppressors, each fed as in a call: 10 ms at a time, with nothing ahead.

Every engine takes a list of mono sounds at 48 kHz and returns, for each, what came out
and how many seconds of processor time it took. Libraries load only when used, so that
the unit tests run without them.
"""

import re
import subprocess
import tempfile
import time
from pathlib import Path

import numpy as np
from scipy.io import wavfile

from noisebench import sounds

RATE = 48000
BLOCK = RATE // 100

DEEPFILTER = (
    "https://github.com/Rikorose/DeepFilterNet/releases/download/v0.5.6/"
    "deep-filter-0.5.6-x86_64-unknown-linux-musl",
    "70775e251eee44c0f2451a1e833326cf8bcbbe304d3e7cd12851e6fce72ef7da",
)
DEEPFILTER_LOW_DELAY = (
    "https://raw.githubusercontent.com/Rikorose/DeepFilterNet/"
    "7b14b895fe7fc42cab72b4a4c1e49c982bd6404b/models/DeepFilterNet3_ll_onnx.tar.gz",
    "5998e58e8ba0e09bb76986ef97b84afa065a571ef282d4a1222f341e3251cf3a",
)
DPDFNET = (
    "https://github.com/k2-fsa/sherpa-onnx/releases/download/"
    "speech-enhancement-models/dpdfnet2_48khz_hr.onnx",
    "0b399f8a58dc4d70d8cd97541f5c39869406145193b957d00a03b66070944928",
)


def fetched(source):
    url, sha256 = source
    return sounds.pinned(url.rsplit("/", 1)[1], sha256, lambda: sounds.download(url))


def in_blocks(process, sound):
    """Feed sound in 10 ms blocks. Returns what came out and the seconds it took.

    A suppressor that returns nothing at first is late by that much, as in a call.
    """
    blocks = np.pad(sound, (0, -len(sound) % BLOCK)).reshape(-1, BLOCK)
    heard, seconds = [], 0
    for block in blocks:
        start = time.perf_counter()
        out = process(block)
        seconds += time.perf_counter() - start
        heard.append(np.concatenate([np.zeros(BLOCK - len(out)), out]))
    return np.concatenate(heard)[: len(sound)], seconds


def to_int16(sound):
    return np.clip(np.round(sound * 32768), -32768, 32767).astype(np.int16)


def nothing(voices):
    return [(voice, 0.0) for voice in voices]


def built_in(voices):
    """WebRTC's own suppressor at "high", the level that WebRTC uses in a call."""
    from aec_audio_processing import AudioProcessor

    def one(voice):
        processor = AudioProcessor(
            enable_aec=False, enable_ns=True, ns_level=2, enable_agc=False, enable_vad=False
        )
        processor.set_stream_format(RATE, 1)

        def process(block):
            return np.frombuffer(processor.process_stream(block.tobytes()), np.int16) / 32768

        return in_blocks(process, to_int16(voice))

    return [one(voice) for voice in voices]


def rnnoise(voices):
    import ctypes

    from pyrnnoise.rnnoise import create, destroy, lib

    pointer = ctypes.POINTER(ctypes.c_float)

    def one(voice):
        state = create()

        def process(block):
            out = np.empty(BLOCK, np.float32)
            lib.rnnoise_process_frame(
                state, out.ctypes.data_as(pointer), block.ctypes.data_as(pointer)
            )
            return out / 32768

        try:
            return in_blocks(process, to_int16(voice).astype(np.float32))
        finally:
            destroy(state)

    return [one(voice) for voice in voices]


def dpdfnet(voices):
    from dpdfnet import StreamEnhancer

    enhancer = StreamEnhancer(model="dpdfnet2_48khz_hr", onnx_path=fetched(DPDFNET))

    def one(voice):
        enhancer.reset()
        return in_blocks(enhancer.process, (to_int16(voice) / 32768).astype(np.float32))

    return [one(voice) for voice in voices]


def deepfilter(voices, model=None):
    """DeepFilterNet's own program, which also works through a file 10 ms at a time."""
    program = fetched(DEEPFILTER)
    program.chmod(0o755)
    choice = ["--model", fetched(model)] if model else []

    def one(voice):
        # One run for each voice, because the program remembers one file into the next.
        with tempfile.TemporaryDirectory(prefix="null9-noise-") as folder:
            file = Path(folder, "voice.wav")
            wavfile.write(file, RATE, to_int16(voice))
            run = subprocess.run(
                [program, "-v", *choice, "--output-dir", Path(folder, "out"), file],
                check=True, capture_output=True, text=True,
            )
            (seconds,) = re.findall(r"\.wav in ([\d.]+)", run.stderr + run.stdout)
            return wavfile.read(Path(folder, "out", file.name))[1] / 32768, float(seconds)

    return [one(voice) for voice in voices]


def deepfilter_low_delay(voices):
    return deepfilter(voices, DEEPFILTER_LOW_DELAY)


ENGINES = {
    "None": nothing,
    "Built in": built_in,
    "RNNoise": rnnoise,
    "DPDFNet-2": dpdfnet,
    "DeepFilterNet3": deepfilter,
    "DeepFilterNet3 low delay": deepfilter_low_delay,
}
