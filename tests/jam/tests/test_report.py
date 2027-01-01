import unittest

from jamtrial import report


def run(delay, **changes):
    return {"delay_ms": delay, "block": 128, "offset_ms": 0, "seconds": 30, "gaps": 0,
            "filled_ms": 0, "skipped": 0, **changes}


class Rows(unittest.TestCase):
    def test_takes_out_what_the_test_adds(self):
        self.assertAlmostEqual(report.without_the_test(run(30, offset_ms=0.9)), 30 - 2.6667 - 0.9, 3)

    def test_middle_and_edges(self):
        row = report.row([run(30), run(40), run(32)])
        self.assertAlmostEqual(row["highest_ms"] - row["lowest_ms"], 10)
        self.assertAlmostEqual(row["delay_ms"], 32 - 2.6667, 3)

    def test_counts_gaps_for_each_minute(self):
        row = report.row([run(30, gaps=3, filled_ms=300), run(30)])
        self.assertAlmostEqual(row["gaps_per_minute"], 3)
        self.assertAlmostEqual(row["filled_in_percent"], 0.5)

    def test_a_run_without_a_delay_still_shows_its_gaps(self):
        row = report.row([run(None, gaps=30)])
        self.assertIn("| Not found | Not found | 60.0 |", report.table({"Bad": row}))


if __name__ == "__main__":
    unittest.main()
