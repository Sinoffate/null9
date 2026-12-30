import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

import numpy as np

from voicebench import __main__, bench, engines, files


class BenchTest(unittest.TestCase):
    def test_the_timed_line_has_ten_words(self):
        self.assertEqual(len(bench.TEN_WORDS.split()), 10)

    def test_mistakes(self):
        self.assertEqual(bench.mistakes("Heal me, now!", "heal me now"), 0)
        self.assertEqual(bench.mistakes("heal me now", "kill me"), 2)
        self.assertEqual(bench.mistakes("brb 5 mins", "B R B five minutes."), 0)

    def test_share_of_wrong_words(self):
        self.assertEqual(bench.share([("one two", "one two"), ("one two", "one")]), 0.25)

    def test_refuses_to_read_with_a_network(self):
        with mock.patch.object(bench, "network_works", return_value=True):
            with self.assertRaises(SystemExit):
                bench.read_all("espeak", ".")
            with self.assertRaises(SystemExit):
                bench.read_line("espeak", ".")

    @unittest.skipIf(sys.platform == "win32", "the firewall does this on Windows")
    def test_a_single_line_is_closed_off_too(self):
        with (
            mock.patch.object(sys, "argv", ["voicebench", "a secret", "--voice", "espeak"]),
            mock.patch.object(bench.subprocess, "run") as run,
        ):
            run.return_value.returncode = 0
            __main__.main()
        command = run.call_args.args[0]
        self.assertEqual(command[:3], ["unshare", "--map-root-user", "--net"])
        self.assertNotIn("a secret", command)
        self.assertEqual(run.call_args.kwargs["input"], "a secret")

    def test_sound_survives_a_file(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "sound.wav"
            sound = np.linspace(-1, 1, 100, dtype=np.float32)
            bench.save(path, sound, 24000)
            samples, rate = engines.read_wav(path.read_bytes())
        self.assertEqual(rate, 24000)
        np.testing.assert_allclose(samples, sound, atol=1e-4)

    def test_a_program_gets_the_text_through_a_pipe(self):
        with mock.patch.object(engines.subprocess, "run") as run:
            run.return_value.stdout = b""
            with mock.patch.object(engines, "read_wav"):
                engines.Espeak().say("a secret")
        self.assertNotIn("a secret", run.call_args.args[0])
        self.assertEqual(run.call_args.kwargs["input"], b"a secret")

    def test_a_changed_download_is_refused(self):
        with tempfile.TemporaryDirectory() as folder:
            source = Path(folder) / "voice.whl"
            source.write_bytes(b"something else")
            cache = Path(folder) / "cache"
            with (
                mock.patch.object(files, "CACHE", cache),
                mock.patch.dict(files.ARCHIVES, {"x": (source.as_uri(), "0" * 64)}),
                self.assertRaises(ValueError),
            ):
                files.fetch("x")
            self.assertEqual(list(cache.iterdir()), [])


if __name__ == "__main__":
    unittest.main()
