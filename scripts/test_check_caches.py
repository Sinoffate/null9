#!/usr/bin/env python3
"""Tests check_caches.py: python3 -I scripts/test_check_caches.py"""

import importlib.util
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("check_caches", HERE / "check_caches.py")
check_caches = importlib.util.module_from_spec(spec)
spec.loader.exec_module(check_caches)


def step(uses, condition=None, key="compiled-${{ x }}", path="call-keys/target", more=""):
    lines = ["jobs:", "  build:", "    steps:", "      - run: echo first", "      - name: Keep it"]
    if condition:
        lines.append(f"        if: {condition}")
    lines += [f"        uses: {uses}@55cc # v6", "        with:", f"          key: {key}", f"          path: {path}"]
    return "\n".join([*lines, more, "      - run: echo last", ""])


PULL = "matrix.name != 'Android' && github.event_name == 'pull_request'"
MAIN = "github.event_name == 'push' && github.ref == 'refs/heads/main'"


class Caches(unittest.TestCase):
    def right(self, text):
        self.assertEqual(check_caches.errors_in(text), [])

    def wrong(self, text):
        self.assertNotEqual(check_caches.errors_in(text), [])

    def test_reads_only_in_pull_requests(self):
        self.right(step("actions/cache/restore", PULL))
        self.wrong(step("actions/cache/restore"))
        self.wrong(step("actions/cache/restore", MAIN))
        self.wrong(step("actions/cache/restore", f"{PULL} || {MAIN}"))
        self.wrong(step("actions/cache/restore", "github.event_name != 'pull_request'"))

    def test_main_may_look_without_reading(self):
        self.right(step("actions/cache/restore", MAIN, more="          lookup-only: true"))
        self.wrong(step("actions/cache/restore", MAIN, more="          lookup-only: false"))

    def test_writes_only_on_main(self):
        self.right(step("actions/cache/save", MAIN))
        self.wrong(step("actions/cache/save"))
        self.wrong(step("actions/cache/save", PULL))
        self.wrong(step("actions/cache/save", "github.ref == 'refs/heads/main'"))

    def test_keeps_files_with_a_hash_anywhere(self):
        self.right(step("actions/cache", key="noise-model-${{ x }}", path="model"))
        self.wrong(step("actions/cache", key="noise-model-${{ x }}"))
        self.wrong(step("actions/cache", key="other-${{ x }}", path="model"))

    def test_refuses_other_caches(self):
        self.wrong(step("Swatinem/rust-cache", PULL))
        self.wrong(step("mozilla-actions/sccache-action", PULL))
        self.wrong(step("actions/cache/restore", PULL, more="          restore-keys: compiled-"))

    def test_refuses_caches_of_other_actions(self):
        self.wrong(step("actions/setup-go", more="          cache: true"))
        self.wrong(step("actions/setup-node", more="          cache: npm"))
        self.right(step("actions/setup-go", more="          cache: false"))


if __name__ == "__main__":
    unittest.main()
