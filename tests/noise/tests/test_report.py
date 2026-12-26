import unittest

from noisebench import report


class TableTest(unittest.TestCase):
    def test_lines_up_as_a_markdown_table(self):
        self.assertEqual(
            report.table(["Option", "Delay"], [["None", "0 ms"], ["Strong", "40 ms"]]),
            "| Option | Delay |\n| --- | --- |\n| None | 0 ms |\n| Strong | 40 ms |",
        )


if __name__ == "__main__":
    unittest.main()
