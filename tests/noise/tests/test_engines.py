import tempfile
import unittest
from pathlib import Path
from unittest import mock

import numpy as np

from noisebench import engines


class InBlocksTest(unittest.TestCase):
    def test_passes_ten_milliseconds_at_a_time(self):
        sizes = []

        def half(block):
            sizes.append(len(block))
            return block / 2

        heard, seconds = engines.in_blocks(half, np.ones(1000, dtype=np.float32))
        self.assertEqual(sizes, [480, 480, 480])
        np.testing.assert_array_equal(heard, np.full(1000, 0.5))
        self.assertGreater(seconds, 0)

    def test_counts_missing_first_output_as_delay(self):
        waiting = []

        def one_late(block):
            waiting.append(block)
            return waiting[-2] if len(waiting) > 1 else block[:0]

        heard, _ = engines.in_blocks(one_late, np.ones(960, dtype=np.float32))
        np.testing.assert_array_equal(heard, [0] * 480 + [1] * 480)


# Stands in for DeepFilterNet's program: only the first file of a run
# comes out whole, as if the program remembered it.
REMEMBERS = """#!/bin/sh
while [ "$1" != --output-dir ]; do shift; done
out=$2; shift 2; mkdir -p "$out"; first=$1
for file; do
  cp "$file" "$out"
  [ "$file" = "$first" ] || head -c 44 "$file" > "$out/${file##*/}"
  echo "Enhanced audio file ${file##*/} in 0.50 (RTF: 0.1)" >&2
done
"""


class DeepFilterTest(unittest.TestCase):
    def test_starts_afresh_for_each_voice(self):
        with tempfile.TemporaryDirectory() as folder:
            program = Path(folder, "program")
            program.write_text(REMEMBERS)
            with mock.patch.object(engines, "fetched", return_value=program):
                results = engines.deepfilter([np.full(960, 0.5), np.full(960, 0.25)])
        self.assertEqual([seconds for _, seconds in results], [0.5, 0.5])
        np.testing.assert_array_equal(results[0][0], np.full(960, 0.5))
        np.testing.assert_array_equal(results[1][0], np.full(960, 0.25))


if __name__ == "__main__":
    unittest.main()
