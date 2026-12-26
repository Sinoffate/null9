import unittest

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


if __name__ == "__main__":
    unittest.main()
