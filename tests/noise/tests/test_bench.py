import unittest

import numpy as np

from noisebench import bench

RATE = 48000


class AfterLeadTest(unittest.TestCase):
    def test_leaves_out_the_second_before_anyone_speaks(self):
        lead, rest = np.full(RATE, 9.0), np.full(RATE, 1.0)
        for part in bench.after_lead(np.concatenate([lead, rest]), np.concatenate([lead, rest])):
            np.testing.assert_array_equal(part, rest)


if __name__ == "__main__":
    unittest.main()
