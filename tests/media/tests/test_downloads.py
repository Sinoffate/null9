import hashlib
import tempfile
import unittest
from pathlib import Path
from unittest import mock

from callbench import downloads


class FetchTest(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = Path(folder.name)
        self.source = self.folder / "source.bin"
        self.source.write_bytes(b"pinned")
        self.good = hashlib.sha256(b"pinned").hexdigest()
        patch = mock.patch.object(downloads, "CACHE", self.folder / "cache")
        patch.start()
        self.addCleanup(patch.stop)

    def test_returns_a_file_that_matches(self):
        path = downloads.fetch(self.source.as_uri(), self.good)
        self.assertEqual(path.read_bytes(), b"pinned")

    def test_refuses_a_file_that_was_changed_at_the_source(self):
        self.source.write_bytes(b"tampered")
        with self.assertRaises(ValueError):
            downloads.fetch(self.source.as_uri(), self.good)

    def test_refuses_a_cached_file_that_was_changed_later(self):
        downloads.fetch(self.source.as_uri(), self.good).write_bytes(b"tampered")
        with self.assertRaises(ValueError):
            downloads.fetch(self.source.as_uri(), self.good)


if __name__ == "__main__":
    unittest.main()
