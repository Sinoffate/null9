"""The voices under comparison. Each turns a line into samples from -1 to 1."""

import asyncio
import io
import shutil
import subprocess
import sys
import tempfile
import wave
from pathlib import Path

import numpy as np

from . import files, phonemes

THREADS = 2


def read_wav(data):
    with wave.open(io.BytesIO(data)) as file:
        if file.getsampwidth() != 2:
            raise ValueError("only 16-bit sound is understood")
        # Programs that write to a pipe can't know the length, so take what is there.
        raw = file.readframes(min(file.getnframes(), len(data) // (2 * file.getnchannels())))
        samples = np.frombuffer(raw[: len(raw) // 2 * 2], np.int16)
        samples = samples.reshape(-1, file.getnchannels())[:, 0]
        return samples.astype(np.float32) / 32768, file.getframerate()


class Program:
    """A voice that the person installed. It runs as a program of its own.

    The text goes in through a pipe. On the command line, every user of the computer
    could read it in the list of programs.
    """

    needs = ()

    def __init__(self):
        self.path = shutil.which(self.program)

    @classmethod
    def available(cls):
        return shutil.which(cls.program) is not None

    def run(self, arguments, text):
        done = subprocess.run(
            [self.path, *arguments], input=text.encode(), capture_output=True, check=True, timeout=60
        )
        return done.stdout


class Espeak(Program):
    program = "espeak-ng"

    def say(self, text):
        return read_wav(self.run(["--stdin", "--stdout", "-v", "en-us"], text))


class Flite(Program):
    program = "flite"

    def say(self, text):
        # Only in a private folder, because Flite can't write to a pipe.
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "line.wav"
            self.run(["-voice", "slt", "-f", "/dev/stdin", "-o", str(path)], text)
            return read_wav(path.read_bytes())


class Rhvoice(Program):
    program = "RHVoice-test"

    def say(self, text):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "line.wav"
            self.run(["-p", "slt", "-o", str(path)], text)
            return read_wav(path.read_bytes())


class Windows:
    """The voices of Windows, which hand the sound to the app instead of playing it."""

    needs = ()

    @classmethod
    def available(cls):
        return sys.platform == "win32"

    def __init__(self):
        from winrt.windows.media.speechsynthesis import SpeechSynthesizer

        self.synthesizer = SpeechSynthesizer()

    @staticmethod
    def voices():
        from winrt.windows.media.speechsynthesis import SpeechSynthesizer

        return [(voice.display_name, voice.language) for voice in SpeechSynthesizer.all_voices]

    def say(self, text):
        return read_wav(asyncio.run(self.stream(text)))

    async def stream(self, text):
        from winrt.windows.storage.streams import DataReader

        stream = await self.synthesizer.synthesize_text_to_stream_async(text)
        reader = DataReader(stream.get_input_stream_at(0))
        await reader.load_async(stream.size)
        data = bytearray(stream.size)
        reader.read_bytes(data)
        return bytes(data)


class Model:
    """A downloaded voice, run by sherpa-onnx, which has no eSpeak NG since version 2.0."""

    @classmethod
    def available(cls):
        return True

    def __init__(self):
        import sherpa_onnx

        self.kit = sherpa_onnx
        self.settings = sherpa_onnx.GenerationConfig()
        model = sherpa_onnx.OfflineTtsModelConfig(num_threads=THREADS)
        self.prepare(model)
        self.voice = sherpa_onnx.OfflineTts(sherpa_onnx.OfflineTtsConfig(model=model))

    def say(self, text):
        made = self.voice.generate(text, self.settings)
        return np.array(made.samples, np.float32), made.sample_rate


class Kokoro(Model):
    needs = ("kokoro", "misaki")

    def prepare(self, model):
        model.kokoro = self.kit.OfflineTtsKokoroModelConfig(
            model=files.find("kokoro", "model.onnx"),
            voices=files.find("kokoro", "voices.bin"),
            tokens=files.find("kokoro", "tokens.txt"),
            lexicon=files.find("kokoro", "lexicon-us-en.txt"),
            lang="en-us",
        )
        self.settings.sid = 3  # "Heart", the voice that its author rates best.
        self.reader = phonemes.Reader(phonemes.load())

    def say(self, text):
        self.settings.phoneme_codepoints = [[ord(sound) for sound in self.reader.read(text)]]
        return super().say(text)


class Supertonic(Model):
    needs = ("supertonic",)

    def prepare(self, model):
        parts = ("duration_predictor", "text_encoder", "vector_estimator", "vocoder")
        model.supertonic = self.kit.OfflineTtsSupertonicModelConfig(
            *(files.find("supertonic", f"{part}.int8.onnx") for part in parts),
            files.find("supertonic", "tts.json"),
            files.find("supertonic", "unicode_indexer.bin"),
            files.find("supertonic", "voice.bin"),
        )
        self.settings.extra = {"lang": "en"}
        self.settings.num_steps = 8


class Pocket(Model):
    needs = ("pocket",)

    def prepare(self, model):
        model.pocket = self.kit.OfflineTtsPocketModelConfig(
            files.find("pocket", "lm_flow.int8.onnx"),
            files.find("pocket", "lm_main.int8.onnx"),
            files.find("pocket", "encoder.onnx"),
            files.find("pocket", "decoder.int8.onnx"),
            files.find("pocket", "text_conditioner.onnx"),
            files.find("pocket", "vocab.json"),
            files.find("pocket", "token_scores.json"),
        )
        # It copies the voice of a recording. This one comes with the model.
        samples, rate = read_wav(Path(files.find("pocket", "bria.wav")).read_bytes())
        self.settings.reference_audio = samples[: 10 * rate].tolist()
        self.settings.reference_sample_rate = rate


ENGINES = {
    "windows": Windows,
    "espeak": Espeak,
    "flite": Flite,
    "rhvoice": Rhvoice,
    "kokoro": Kokoro,
    "supertonic": Supertonic,
    "pocket": Pocket,
}
