"""Tests for the plugin in scripts/review-comments/. Posts nothing.

Run: python3 -I scripts/test_review_comments.py
"""

import importlib.util
import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

PLUGIN = Path(__file__).resolve().parent / "review-comments"
HOOK = PLUGIN / "hooks/allow_review_comment.py"
APPROVAL = "Review by security-engineer at `0123abc`: approved.\n\nRead the whole change.\n"

sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("allow_review_comment", HOOK)
hook = importlib.util.module_from_spec(spec)
spec.loader.exec_module(hook)


class HookTest(unittest.TestCase):
    def setUp(self):
        parent = tempfile.TemporaryDirectory()
        self.addCleanup(parent.cleanup)
        self.outside = Path(parent.name).resolve()
        self.folder = self.outside / "reviews"
        self.folder.mkdir(mode=0o700)
        self.file = self.folder / "pr-506.md"
        self.file.write_text(APPROVAL)
        self.good = self.command()

    def command(self, number="506", file=None):
        return (
            f"gh api repos/sinoffate/null9/issues/{number}/comments"
            f" -F body=@{file or self.file} --jq .html_url"
        )

    def allowed(self, command=None, tool="Bash", event="PreToolUse", **options):
        return hook.allows(
            {
                "hook_event_name": event,
                "tool_name": tool,
                "tool_input": {"command": command or self.good, **options},
            },
            str(self.folder),
        )


class Allowed(HookTest):
    def test_the_exact_command(self):
        self.assertTrue(self.allowed())
        self.assertTrue(self.allowed(description="Post the review", timeout=60000))

    def test_each_opening_of_a_review(self):
        for opening in (
            "Review by qc-reviewer\n\nApproved.",
            "Review by security-engineer (second reviewer) at `0123abc`: approved.",
            "Independent review for security-engineer at `0123abc`",
            "Pre-review for qc-reviewer at `0123abc`: nothing that must be fixed.",
        ):
            with self.subTest(opening):
                self.file.write_text(opening)
                self.assertTrue(self.allowed())


class RefusedCommands(HookTest):
    def test_anything_added(self):
        for command in (
            f"{self.good}; id",
            f"{self.good} && id",
            f"{self.good} || id",
            f"{self.good} | sh",
            f"{self.good} & id",
            f"{self.good}\nid",
            f"{self.good}\n",
            f"{self.good}\r",
            f"{self.good} ",
            f" {self.good}",
            f"id; {self.good}",
            f"id\n{self.good}",
            f"cd / && {self.good}",
            f"GH_HOST=example.com {self.good}",
            f"sudo {self.good}",
            f"({self.good})",
            f"$({self.good})",
            f"{self.good} > /tmp/x",
            f"{self.good} # note",
            f"{self.good} -X DELETE",
            f"{self.good} --method PATCH",
            f"{self.good} -F state=closed",
            f"{self.good} -F body=@{self.file}",
            f"{self.good} --hostname example.com",
            f"{self.good} -H x:y",
            self.good.replace(" -F", " -X PATCH -F"),
            self.good.replace(" -F", " --input /etc/passwd -F"),
            self.good.replace(" -F", "  -F"),
            self.good.replace(" -F", "\t-F"),
            self.good.replace(" -F", " \\\n-F"),
        ):
            with self.subTest(command):
                self.assertFalse(self.allowed(command))

    def test_anything_changed(self):
        for old, new in (
            ("gh api", "/tmp/gh api"),
            ("gh api", "./gh api"),
            ("gh api", "gh  api"),
            ("-F", "-f"),
            ("-F", "--field"),
            ("body=@", "body="),
            ("body=@", "state=@"),
            ("body=@", "'body=@'"),
            (".html_url", ".body"),
            (".html_url", "'.html_url'"),
            (" --jq .html_url", ""),
            ("repos/sinoffate", "/repos/sinoffate"),
            ("repos/sinoffate", "https://example.com/repos/sinoffate"),
            ("sinoffate/null9", "sinoffate/other"),
            ("sinoffate/null9", "someone/null9"),
            ("sinoffate/null9", "{owner}/{repo}"),
            ("/issues/", "/pulls/"),
            ("/comments", "/comments/1"),
            ("/comments", "/comments?x=1"),
            ("/comments", ""),
            ("/comments", "/labels"),
        ):
            with self.subTest(old=old, new=new):
                command = self.good.replace(old, new)
                self.assertNotEqual(command, self.good)
                self.assertFalse(self.allowed(command))

    def test_a_number_that_is_not_only_digits(self):
        for number in (
            "", "0", "012", "-1", "+1", "5.6", "1e3", "506/", "*", "[0-9]", "$N", "$(id)",
            "`id`", "{1,2}", "506/comments/1", "comments/1", "506/../7", "../pulls/5",
            "506%2F..", "506 507", "٥٠٦", "５０６", "9" * 12,
        ):
            with self.subTest(number):
                self.assertFalse(self.allowed(self.command(number)))

    def test_a_file_outside_the_folder(self):
        secret = self.outside / "secret.md"
        secret.write_text(APPROVAL)
        (self.folder / "deeper").mkdir()
        (self.folder / "deeper/a.md").write_text(APPROVAL)
        for file in (
            secret,
            f"{self.folder}/../secret.md",
            f"{self.folder}/./pr-506.md",
            f"{self.folder}//pr-506.md",
            f"{self.folder}/deeper/a.md",
            f"{self.folder}2/pr-506.md",
            "/etc/passwd",
            "pr-506.md",
            "reviews/pr-506.md",
            "~/pr-506.md",
            "-",
        ):
            with self.subTest(file):
                self.assertFalse(self.allowed(self.command(file=file)))

    def test_a_file_name_the_shell_or_gh_could_read_differently(self):
        for name in (
            "*.md", "?.md", "$HOME.md", "$(id).md", "`id`.md", "{a,b}.md", "a b.md",
            "'a'.md", '"a".md', "a\\b.md", "a;id.md", "a.md#b.md", "A.md", "é.md",
            ".hidden.md", "-a.md", "a.txt", "a", ".md", "a.md.md", "a" * 200 + ".md",
        ):
            with self.subTest(name):
                try:
                    (self.folder / name).write_text(APPROVAL)
                except OSError:
                    pass
                self.assertFalse(self.allowed(self.command(file=f"{self.folder}/{name}")))

    def test_another_tool_event_or_option(self):
        self.assertFalse(self.allowed(tool="Monitor"))
        self.assertFalse(self.allowed(tool="PowerShell"))
        self.assertFalse(self.allowed(event="PermissionRequest"))
        self.assertFalse(self.allowed(run_in_background=True))
        self.assertFalse(self.allowed(dangerouslyDisableSandbox=True))
        self.assertFalse(self.allowed(something_new=1))

    def test_the_first_rule_let_these_through(self):
        # `Bash(gh api repos/sinoffate/null9/issues/*/comments -F body=@*)`, pull request 538.
        for command in (
            f"gh api repos/sinoffate/null9/issues/5 -X PATCH -F state=closed -F a=/comments -F body=@{self.file}",
            f"gh api repos/sinoffate/null9/issues/comments/7 -X DELETE -F a=/comments -F body=@{self.file}",
            "gh api repos/sinoffate/null9/issues/5/comments -F body=@/root/.netrc",
        ):
            with self.subTest(command):
                self.assertFalse(self.allowed(command))


class RefusedFiles(HookTest):
    def test_a_missing_file(self):
        self.file.unlink()
        self.assertFalse(self.allowed())

    def test_a_symbolic_link(self):
        target = self.outside / "secret.md"
        target.write_text(APPROVAL)
        self.file.unlink()
        self.file.symlink_to(target)
        self.assertFalse(self.allowed())

    def test_a_second_hard_link(self):
        os.link(self.file, self.outside / "same.md")
        self.assertFalse(self.allowed())

    def test_something_that_is_not_a_file(self):
        self.file.unlink()
        self.file.mkdir()
        self.assertFalse(self.allowed())
        self.file.rmdir()
        os.mkfifo(self.file)
        self.assertFalse(self.allowed())

    def test_a_folder_that_is_a_link(self):
        real = self.outside / "real"
        self.folder.rename(real)
        self.folder.symlink_to(real)
        self.assertFalse(self.allowed())

    def test_a_folder_below_a_link(self):
        link = self.outside / "link"
        link.symlink_to(self.outside)
        self.folder = link / "reviews"
        self.assertFalse(self.allowed(self.command(file=self.folder / "pr-506.md")))

    def test_a_folder_others_can_write_to(self):
        for mode in (0o770, 0o702):
            with self.subTest(oct(mode)):
                self.folder.chmod(mode)
                self.assertFalse(self.allowed())

    def test_a_file_others_can_write_to(self):
        for mode in (0o620, 0o602):
            with self.subTest(oct(mode)):
                self.file.chmod(mode)
                self.assertFalse(self.allowed())

    def test_text_that_is_not_a_review(self):
        for text in (
            b"",
            b"\n" + APPROVAL.encode(),
            b" " + APPROVAL.encode(),
            b"root:x:0:0:root:/root:/bin/bash\n",
            b"SECRET=1\n" + APPROVAL.encode(),
            b"review by security-engineer",
            b"Review by someone-else",
            b"Review by security-engineers",
            b"Review by\nsecurity-engineer",
            b"Handing to: qc-reviewer",
            APPROVAL.encode() + b"\xff",
            APPROVAL.encode() + b"\0",
            APPROVAL.encode() + b"a" * 65536,
        ):
            with self.subTest(text[:40]):
                self.file.write_bytes(text)
                self.assertFalse(self.allowed())

    def test_text_that_seems_to_hold_a_secret(self):
        # Put together here, so that the search for committed secrets finds none.
        for secret in (
            "ghp" + "_" + "a1B2" * 9,
            "ghs" + "_" + "a1B2" * 9,
            "github" + "_pat_" + "a1B2" * 9,
            "sk-ant" + "-api03-" + "a1B2" * 9,
            "-----BEGIN " + "PRIVATE KEY-----",
            "-----BEGIN OPENSSH " + "PRIVATE KEY-----",
        ):
            with self.subTest(secret[:12]):
                self.file.write_text(f"{APPROVAL}\n{secret}\n")
                self.assertFalse(self.allowed())

    def test_text_that_only_names_a_kind_of_secret(self):
        self.file.write_text(f"{APPROVAL}\nNo `ghp_` token or private key is logged.\n")
        self.assertTrue(self.allowed())


class WholeProgram(unittest.TestCase):
    """Runs the hook the way Claude Code does."""

    def run_hook(self, text):
        done = subprocess.run(
            [sys.executable, "-I", str(HOOK)], input=text, capture_output=True, timeout=20
        )
        self.assertEqual((done.returncode, done.stderr), (0, b""))
        return done.stdout

    def test_says_allow_and_nothing_else(self):
        # The real folder, since the program takes no other.
        folder = Path(hook.FOLDER)
        made = not folder.exists()
        folder.mkdir(mode=0o700, exist_ok=True)
        if made:
            self.addCleanup(folder.rmdir)
        file = folder / f"test-{os.getpid()}.md"
        file.write_text(APPROVAL)
        file.chmod(0o600)
        self.addCleanup(file.unlink)
        event = {
            "hook_event_name": "PreToolUse",
            "tool_name": "Bash",
            "tool_input": {
                "command": "gh api repos/sinoffate/null9/issues/506/comments"
                f" -F body=@{file} --jq .html_url"
            },
        }
        output = json.loads(self.run_hook(json.dumps(event).encode()))
        self.assertEqual(output["hookSpecificOutput"]["permissionDecision"], "allow")
        self.assertEqual(output["hookSpecificOutput"]["hookEventName"], "PreToolUse")
        event["tool_input"]["command"] += "; id"
        self.assertEqual(self.run_hook(json.dumps(event).encode()), b"")

    def test_stays_silent_on_input_it_does_not_understand(self):
        for text in (
            b"", b"{", b"[]", b"null", b"{}", b"\xff", b'{"tool_input": null}',
            b'{"hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":[]}',
            b'{"hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":["gh"]}}',
            b"[" * 100000,
        ):
            with self.subTest(text[:40]):
                self.assertEqual(self.run_hook(text), b"")


class Files(unittest.TestCase):
    def test_the_plugin_holds_one_hook_and_nothing_else(self):
        found = {str(p.relative_to(PLUGIN)) for p in PLUGIN.rglob("*") if p.is_file()}
        self.assertEqual(
            found,
            {
                ".claude-plugin/plugin.json",
                "README.md",
                "hooks/allow_review_comment.py",
                "hooks/hooks.json",
            },
        )
        manifest = json.loads((PLUGIN / ".claude-plugin/plugin.json").read_text())
        self.assertLessEqual(set(manifest), {"name", "version", "description", "author"})
        hooks = json.loads((PLUGIN / "hooks/hooks.json").read_text())["hooks"]
        self.assertEqual(list(hooks), ["PreToolUse"])
        (group,) = hooks["PreToolUse"]
        self.assertEqual(group["matcher"], "Bash")
        (entry,) = group["hooks"]
        self.assertEqual(entry["command"], "python3")
        self.assertEqual(
            entry["args"], ["-I", "${CLAUDE_PLUGIN_ROOT}/hooks/allow_review_comment.py"]
        )

    def test_the_readme_names_the_real_folder(self):
        self.assertIn(hook.FOLDER, (PLUGIN / "README.md").read_text())


if __name__ == "__main__":
    unittest.main()
