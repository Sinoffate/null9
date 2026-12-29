"""Tests the parts that turn measurements into numbers. They need no server and no app."""

import contextlib
import io
import json
import tempfile
import unittest
from pathlib import Path
from unittest import mock

import compare
import server
import sizes


class Numbers(unittest.TestCase):
    def test_spread_is_in_milliseconds(self):
        values = [n / 1000 for n in range(1, 101)]
        self.assertEqual(server.spread(values), {"median_ms": 50.5, "p95_ms": 96})

    def test_compares_medians_and_leaves_gaps(self):
        with tempfile.TemporaryDirectory() as name:
            files = []
            for number, memory in enumerate((3, 1, 2)):
                files.append(Path(name, f"{number}.json"))
                files[-1].write_text(json.dumps({"idle": {"mb": memory, "busiest": ["a"]}}))
            new = Path(name, "new.json")
            new.write_text(json.dumps({"idle": {"mb": 1, "threads": 4}}))
            arguments = ["", "old=" + ",".join(map(str, files)), f"new={new}"]
            shown = io.StringIO()
            with mock.patch("sys.argv", arguments), contextlib.redirect_stdout(shown):
                compare.main()
        self.assertEqual(shown.getvalue().splitlines(), [
            "| What | old | new |",
            "| --- | --- | --- |",
            "| idle / mb | 2 (1 to 3) | 1 |",
            "| idle / threads |  | 4 |",
        ])

    def test_sizes_count_every_byte(self):
        self.assertLess(sizes.squeezed(io.BytesIO(bytes(3_000_000))), 10_000)


if __name__ == "__main__":
    unittest.main()
