"""Tests for version.py, sign.py, test_builds.py, make_test_keys.py, small_android.py and fdroid_list.py, with throwaway keys and a stand-in for GitHub.

Run with the folder that holds the six built files: python3 -I release/test_release.py built
"""

import base64
import gzip
import hashlib
import json
import lzma
import os
import pty
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))

import fdroid_list  # noqa: E402
import sign  # noqa: E402
import test_builds  # noqa: E402
import version  # noqa: E402

BUILT = None
TAG = "0.3.0"
COMMIT = "c" * 40
MAIN = "d" * 40
OLD = "e" * 40
MIDDLE = "b" * 40
PASSWORD = "only for this test"
FILES = (
    "null9-windows-x64.exe", "null9-linux-x64.tar.gz", "null9-linux-x64.tar.xz", "null9-android.apk",
    "null9-android-arm64.apk", "null9-server-linux-x64.tar.gz",
)

FAKE_GH = '''#!/usr/bin/env python3
import hashlib, json, os, shutil, sys
from pathlib import Path
home = Path(os.environ["FAKE_GH"])
state = json.loads((home / "state.json").read_text())
args = sys.argv[1:]
def after(flag):
    return args[args.index(flag) + 1]
if args[0] == "api":
    path = args[-1].removeprefix("repos/Sinoffate/null9/")
    if path not in state["api"]:
        sys.exit("not found: " + path)
    answer = state["api"][path]
    print(answer if isinstance(answer, str) else json.dumps(answer))
elif args[:2] == ["release", "view"]:
    names = [{"name": file.name} for file in (home / "draft").iterdir()]
    print(json.dumps({"isDraft": state["draft"], "assets": names}))
elif args[:2] == ["release", "download"]:
    shutil.copy(home / "draft" / after("-p"), after("-D"))
elif args[:2] == ["release", "upload"]:
    for file in args[args.index("--clobber") + 1:]:
        shutil.copy(file, home / "draft")
elif args[:2] == ["attestation", "verify"]:
    flags = {flag: after(flag) for flag in state["proof"]["flags"]}
    digest = hashlib.sha256(Path(args[2]).read_bytes()).hexdigest()
    subjects = state["proof"]["subjects"]
    if flags != state["proof"]["flags"] or "--deny-self-hosted-runners" not in args:
        sys.exit("wrong workflow or commit")
    if digest not in [subject["digest"]["sha256"] for subject in subjects]:
        sys.exit("no proof")
    print(json.dumps([{"verificationResult": {"statement": {"subject": subjects}}}]))
else:
    sys.exit("unexpected: " + " ".join(args))
'''


def on_terminal(command, answers, env):
    """Run a command on a terminal, and answer each prompt it shows."""
    pid, terminal = pty.fork()
    if pid == 0:
        os.execvpe(command[0], command, env)
    output, seen = "", 0
    while True:
        try:
            chunk = os.read(terminal, 4096)
        except OSError:
            break
        if not chunk:
            break
        output += chunk.decode(errors="replace")
        for prompt, answer in answers:
            found = re.search(prompt, output[seen:])
            if found:
                seen += found.end()
                os.write(terminal, answer.encode() + b"\n")
    return os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1]), output


def ed25519():
    """What to add so that the installed minisign makes the kind of key the app knows."""
    shown = subprocess.run(["minisign", "-v"], check=True, capture_output=True, text=True).stdout
    return ["-E"] if int(re.match(r"minisign (\d+)", shown)[1]) >= 2 else []


def make_update_key(folder, name):
    code, output = on_terminal(
        ["minisign", "-G", *ed25519(), "-p", str(folder / f"{name}.pub"), "-s", str(folder / f"null9-{name}.key")],
        [("Password: ", PASSWORD), (r"Password \(one more time\): ", PASSWORD)],
        os.environ,
    )
    assert code == 0, output


def make_android_key(folder):
    file = folder / "null9-android.p12"
    subprocess.run(
        ["keytool", "-genkeypair", "-keystore", file, "-storetype", "PKCS12", "-alias", "null9",
         "-keyalg", "RSA", "-keysize", "4096", "-validity", "10000", "-dname", "CN=Null9",
         "-storepass", PASSWORD],
        check=True, capture_output=True,
    )
    certificate = subprocess.run(
        ["keytool", "-exportcert", "-keystore", file, "-alias", "null9", "-storepass", PASSWORD],
        check=True, capture_output=True,
    ).stdout
    (folder / "android.sha256").write_text(hashlib.sha256(certificate).hexdigest() + "\n")


class SignTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.keys = Path(tempfile.mkdtemp())
        for name in ("main", "backup"):
            make_update_key(cls.keys, name)
        make_android_key(cls.keys)

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.keys)

    def setUp(self):
        self.home = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.home)
        self.draft = self.home / "draft"
        self.draft.mkdir()
        for name in FILES:
            shutil.copy(BUILT / name, self.draft)
        (self.home / "tmp").mkdir()
        (self.home / "bin").mkdir()
        (self.home / "bin/gh").write_text(FAKE_GH)
        (self.home / "bin/gh").chmod(0o755)
        workflow = "Sinoffate/null9/.github/workflows/release.yml"
        self.state = {
            "draft": True,
            "api": {
                f"git/ref/tags/{TAG}": {"object": {"type": "tag", "sha": "a" * 40}},
                f"git/tags/{'a' * 40}": {"object": {"type": "commit", "sha": COMMIT}},
                "git/ref/heads/main": {"object": {"type": "commit", "sha": MAIN}},
                f"compare/{COMMIT}...{MAIN}": {"status": "ahead"},
                "releases?per_page=100": [],
            },
            "proof": {
                "flags": {
                    "-R": "Sinoffate/null9", "--signer-workflow": workflow,
                    "--signer-digest": COMMIT, "--source-digest": COMMIT,
                    "--source-ref": f"refs/tags/{TAG}",
                },
                "subjects": [
                    {"name": name, "digest": {
                        "sha256": hashlib.sha256((BUILT / name).read_bytes()).hexdigest()}}
                    for name in FILES
                ],
            },
        }
        self.add_commits([(COMMIT, 2, "Newest change"), (MIDDLE, 1, "Older change")], sign.START)
        self.publish_keys(COMMIT, self.keys)
        self.addCleanup((self.keys / "last-signed.json").unlink, missing_ok=True)

    def add_commits(self, commits, base):
        parents = [commit for commit, _, _ in commits[1:]] + [base]
        self.state["api"][f"commits?sha={commits[0][0]}&per_page=100"] = [
            {"sha": commit, "parents": [{"sha": parent}]}
            for (commit, _, _), parent in zip(commits, parents)
        ]
        for commit, number, title in commits:
            self.state["api"][f"commits/{commit}/pulls"] = [{
                "number": number, "title": title, "merged_at": "2026-12-26T00:00:00Z",
                "base": {"ref": "main"}, "merge_commit_sha": commit,
            }]

    def signed_before(self, folder):
        """The owner signed 0.2.0 at OLD, which held the public keys in this folder."""
        (self.keys / "last-signed.json").write_text(
            json.dumps({"version": "0.2.0", "commit": OLD}))
        self.add_commits([(COMMIT, 2, "Newest change"), (MIDDLE, 1, "Older change")], OLD)
        self.publish_keys(OLD, folder)

    def other_keys(self):
        other = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, other)
        for name in ("main", "backup"):
            make_update_key(other, name)
        shutil.copy(self.keys / "android.sha256", other)
        return other

    def publish_keys(self, commit, folder):
        for name in ("main.pub", "backup.pub", "android.sha256"):
            path = f"contents/app/release-keys/{name}?ref={commit}"
            self.state["api"][path] = (folder / name).read_text()

    def sign(self, *extra, confirm=TAG, replace="replace keys"):
        (self.home / "state.json").write_text(json.dumps(self.state))
        env = {
            **os.environ, "FAKE_GH": str(self.home), "TMPDIR": str(self.home / "tmp"),
            "PATH": f"{self.home / 'bin'}:{os.environ['PATH']}",
        }
        return on_terminal(
            [sys.executable, "-I", str(HERE / "sign.py"), TAG, "--keys", str(self.keys), *extra],
            [
                ("to go on: ", replace),
                ("to sign it: ", confirm),
                ("Keystore password for signer #1: ", PASSWORD),
                (r"Password( \([^)]*\.key\))?: ", PASSWORD),
                ("in the draft release: ", "yes"),
            ],
            env,
        )

    def assert_refused(self, words, *extra, **options):
        code, output = self.sign(*extra, **options)
        self.assertNotEqual(code, 0, output)
        self.assertIn(words, output)
        self.assertEqual({file.name for file in self.draft.iterdir()}, set(FILES))

    def check_signed(self, key, *extra):
        code, output = self.sign(*(["--backup"] if key == "backup" else []), *extra)
        self.assertEqual(code, 0, output)
        self.assertNotIn(PASSWORD, output)
        subprocess.run(
            ["minisign", "-V", "-p", self.keys / f"{key}.pub", "-m",
             self.draft / "null9-update.json"], check=True, capture_output=True,
        )
        listed = json.loads((self.draft / "null9-update.json").read_text())
        self.assertEqual((listed["format"], listed["version"]), (1, TAG))
        self.assertEqual([file["name"] for file in listed["files"]], list(FILES))
        for file in listed["files"]:
            content = (self.draft / file["name"]).read_bytes()
            self.assertEqual(file["size"], len(content))
            self.assertEqual(file["sha256"], hashlib.sha256(content).hexdigest())
        for name in ("null9-android.apk", "null9-android-arm64.apk"):
            shown = subprocess.run(
                ["apksigner", "verify", "--print-certs", self.draft / name],
                check=True, capture_output=True, text=True,
            ).stdout
            self.assertIn((self.keys / "android.sha256").read_text().strip(), shown)
        self.assertEqual(
            json.loads((self.keys / "last-signed.json").read_text()),
            {"version": TAG, "commit": COMMIT},
        )
        return output

    def test_signs_with_the_main_key(self):
        self.check_signed("main")

    def test_signs_with_the_backup_key(self):
        self.check_signed("backup")

    def release_before(self, keys):
        self.state["api"]["releases?per_page=100"] = [
            {"tag_name": tag, "draft": False, "prerelease": False} for tag in ("0.2.0", "0.1.0")
        ]
        self.state["api"]["git/ref/tags/0.2.0"] = {"object": {"type": "commit", "sha": OLD}}
        self.publish_keys(OLD, keys)

    def test_accepts_a_key_that_the_last_release_knows(self):
        self.release_before(self.keys)
        self.check_signed("main")

    def test_refuses_a_key_that_the_last_release_does_not_know(self):
        self.release_before(self.other_keys())
        self.assert_refused("would not accept this key")

    def test_lists_every_change_in_the_first_version(self):
        output = self.check_signed("main")
        self.assertIn("It is the first version:", output)
        self.assertIn("#2 Newest change", output)
        self.assertIn("#1 Older change", output)

    def test_lists_every_change_since_the_last_signed_version(self):
        self.signed_before(self.keys)
        output = self.check_signed("main")
        self.assertIn("Since 0.2.0, which you signed last:", output)
        self.assertIn("#1 Older change", output)
        self.assertIn(f"compare/{OLD}...{COMMIT}", output)
        self.assertNotIn("WARNING", output)

    def test_a_title_cannot_hide_another_line(self):
        pull = self.state["api"][f"commits/{MIDDLE}/pulls"][0]
        pull["title"] = "Older\x1b[1A\x1b[2K\r\u202echange é"
        output = self.check_signed("main")
        self.assertIn("#1 Older?[1A?[2K??change é", output)

    def test_refuses_an_older_commit_without_a_pull_request(self):
        self.state["api"][f"commits/{MIDDLE}/pulls"] = []
        self.assert_refused(f"{MIDDLE} did not come from a merged pull request")

    def test_refuses_a_commit_that_a_pull_request_only_names(self):
        self.state["api"][f"commits/{MIDDLE}/pulls"][0]["merge_commit_sha"] = COMMIT
        self.assert_refused(f"{MIDDLE} did not come from a merged pull request")

    def test_refuses_a_merge_of_two_lines(self):
        listed = self.state["api"][f"commits?sha={COMMIT}&per_page=100"]
        listed[0]["parents"].append({"sha": OLD})
        self.assert_refused("in a straight line")

    def test_refuses_foreign_update_keys_in_the_first_version(self):
        self.publish_keys(COMMIT, self.other_keys())
        self.assert_refused("The update keys in 0.3.0 are not the ones in")

    def test_warns_about_new_update_keys(self):
        self.signed_before(self.keys)
        self.publish_keys(COMMIT, self.other_keys())
        self.assert_refused("WARNING: 0.3.0 replaces the update keys of 0.2.0")

    def test_refuses_new_update_keys_that_are_not_the_owners(self):
        self.signed_before(self.keys)
        self.publish_keys(COMMIT, self.other_keys())
        self.assert_refused("are not the ones in", "--new-keys", str(self.other_keys()))

    def test_asks_before_replacing_the_update_keys(self):
        new = self.other_keys()
        self.release_before(self.keys)
        self.signed_before(self.keys)
        self.publish_keys(COMMIT, new)
        self.assert_refused("Nothing was signed", "--new-keys", str(new), replace="no")
        self.check_signed("backup", "--new-keys", str(new))

    def test_refuses_another_android_key(self):
        path = f"contents/app/release-keys/android.sha256?ref={COMMIT}"
        self.state["api"][path] = "0" * 64
        self.assert_refused("not the Android key")

    def test_refuses_a_commit_that_is_not_on_main(self):
        self.state["api"][f"compare/{COMMIT}...{MAIN}"]["status"] = "diverged"
        self.assert_refused("is not on main")

    def test_refuses_a_commit_without_a_merged_pull_request(self):
        self.state["api"][f"commits/{COMMIT}/pulls"][0]["merged_at"] = None
        self.assert_refused("did not come from a merged pull request")

    def test_refuses_a_published_release(self):
        self.state["draft"] = False
        self.assert_refused("already published")

    def test_refuses_a_changed_file(self):
        with open(self.draft / FILES[0], "ab") as file:
            file.write(b"changed")
        self.assert_refused("no proof")

    def test_refuses_a_real_file_under_another_name(self):
        shutil.copy(self.draft / FILES[1], self.draft / FILES[0])
        self.assert_refused("not about a file named null9-windows-x64.exe")

    def test_refuses_a_build_of_another_commit(self):
        self.state["proof"]["flags"]["--source-digest"] = OLD
        self.assert_refused("wrong workflow or commit")

    def test_signs_nothing_without_a_yes(self):
        self.assert_refused("Nothing was signed", confirm="no")

    def test_says_when_the_keys_are_not_connected(self):
        self.assert_refused("Is the drive with the keys connected?", "--keys", str(self.home))


FAKE_GH_WRITES = '''#!/usr/bin/env python3
import json, os, shutil, sys
from pathlib import Path
home = Path(os.environ["FAKE_GH"])
state = json.loads((home / "state.json").read_text())
args = sys.argv[1:]
with open(home / "calls", "a") as file:
    file.write(json.dumps(args) + "\\n")
def after(flag):
    return args[args.index(flag) + 1]
if args[0] == "api":
    path = args[-1].removeprefix("repos/Sinoffate/null9/")
    if "-X" in args and after("-X") != "GET":
        sent = json.loads(sys.stdin.read())
        if after("-X") == "POST":
            state["api"][path]["branch_policies"].append(sent)
        else:
            state["api"][path] = sent
        (home / "state.json").write_text(json.dumps(state))
    elif path == "environments/test-builds/secrets?per_page=100":
        names = [file.name for file in (home / "secrets").glob("*")]
        print(json.dumps({"secrets": [{"name": name} for name in names]}))
    else:
        print(json.dumps(state["api"][path]))
elif args[:2] == ["secret", "set"]:
    (home / "secrets").mkdir(exist_ok=True)
    (home / "secrets" / args[2]).write_text(sys.stdin.read())
elif args[:2] == ["release", "create"]:
    (home / "out").mkdir()
    for file in args[args.index("--notes-file") + 1:]:
        shutil.copy(file, home / "out")
elif args[:2] == ["release", "download"]:
    shutil.copy(home / "released" / args[2] / after("-p"), after("-D"))
elif args[:2] != ["release", "delete"]:
    sys.exit("unexpected: " + " ".join(args))
'''


class WithTestKeys(unittest.TestCase):
    """A copy of the repository, and a stand-in for GitHub that keeps what it gets."""

    rules = "environments/test-builds/deployment-branch-policies"

    def setUp(self):
        self.home = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.home)
        (self.home / "bin").mkdir()
        (self.home / "bin/gh").write_text(FAKE_GH_WRITES)
        (self.home / "bin/gh").chmod(0o755)
        (self.home / "tmp").mkdir()
        # A copy, because the publish step reads the app's files.
        shutil.copytree(HERE, self.home / "repo/release", ignore=shutil.ignore_patterns("__pycache__"))
        keys = self.home / "repo/app/release-keys"
        keys.mkdir(parents=True)
        (self.home / "repo/app/pubspec.yaml").write_text("name: null9\nversion: 0.3.0+2\n")
        (self.home / "repo/app/CHANGELOG.md").write_text(
            "# Patch notes\n\n## 0.3.0 - Not released yet\n\n### New\n\n- Watch\n  shares.\n")
        self.built = self.home / "built"
        self.built.mkdir()
        for name in FILES:
            shutil.copy(BUILT / name, self.built)
        self.set_state({self.rules: {"branch_policies": []}})

    def set_state(self, answers):
        (self.home / "state.json").write_text(json.dumps({"api": answers}))

    def run_script(self, name, *arguments, **extra):
        env = {
            **os.environ, "FAKE_GH": str(self.home), "TMPDIR": str(self.home / "tmp"),
            "PATH": f"{self.home / 'bin'}:{os.environ['PATH']}", **extra,
        }
        return subprocess.run(
            [sys.executable, "-I", self.home / "repo/release" / name, *arguments],
            env=env, capture_output=True, text=True, stdin=subprocess.DEVNULL,
        )

    def calls(self, *start):
        lines = (self.home / "calls").read_text().splitlines()
        return [call for call in map(json.loads, lines) if call[:len(start)] == list(start)]

    def make_keys(self):
        done = self.run_script("make_test_keys.py", "versions")
        self.assertEqual(done.returncode, 0, done.stderr)
        public = done.stdout.splitlines()[-1]
        (self.home / "repo/app/release-keys/test.pub").write_text(
            f"untrusted comment: test\n{public}\n")
        secret = {file.name: file.read_text() for file in (self.home / "secrets").iterdir()}
        for value in secret.values():
            self.assertNotIn(value.strip().splitlines()[-1], done.stdout + done.stderr)
        self.assertEqual(list((self.home / "tmp").iterdir()), [], "a key was left behind")
        return secret

    @staticmethod
    def release(tag, prerelease=True):
        return {"tag_name": tag, "draft": False, "prerelease": prerelease}


class TestBuildsTest(WithTestKeys):
    """Makes the test keys as the owner does, then publishes with them as GitHub does."""

    def pretend_minisign(self, version, kind_by_default):
        """Makes keys of the new kind, marked "SL", unless -E asks for the one the app knows."""
        file = self.home / "bin/minisign"
        file.write_text(f"""#!/usr/bin/env python3
import base64, subprocess, sys
from pathlib import Path
args = sys.argv[1:]
if args == ["-v"]:
    sys.exit(print("minisign {version}"))
known = "-E" in args
if known:
    args.remove("-E")
if "-G" in args:
    args += {ed25519()!r}
done = subprocess.run([{shutil.which("minisign")!r}, *args]).returncode
if "-G" in args and not known and {kind_by_default!r} == "SL":
    public = Path(args[args.index("-p") + 1])
    comment, key = public.read_text().splitlines()
    key = base64.b64encode(b"SL" + base64.b64decode(key)[2:]).decode()
    public.write_text(comment + "\\n" + key + "\\n")
sys.exit(done)
""")
        file.chmod(0o755)

    def test_asks_new_minisign_for_a_key_that_the_app_knows(self):
        self.pretend_minisign("2.0.1", "SL")
        self.make_keys()

    def test_stores_nothing_when_the_app_could_not_use_the_key(self):
        self.pretend_minisign("1.0", "SL")
        done = self.run_script("make_test_keys.py", "versions")
        self.assertNotEqual(done.returncode, 0)
        self.assertIn("Nothing was stored", done.stderr)
        self.assertEqual(self.calls("secret"), [])

    def publish(self, number, releases, change=None, **secret):
        old = "# Patch notes\n\n## 0.3.0 - Not released yet\n\n### New\n"
        self.set_state({
            "releases?per_page=100": releases,
            f"compare/0.3.0-test.9...{COMMIT}": change,
            "releases/tags/0.3.0-test.9": {"body": "- Before."},
            "contents/app/CHANGELOG.md?ref=0.3.0-test.9": {
                "content": base64.encodebytes(old.encode()).decode()},
        })
        changes = "- A."
        if change:
            done = self.run_script("test_builds.py", "notes", str(number), GITHUB_SHA=COMMIT)
            self.assertEqual(done.returncode, 0, done.stderr)
            changes = done.stdout
        return self.run_script(
            "test_builds.py", "publish", str(number), self.built, GITHUB_SHA=COMMIT,
            NOTES=changes, **secret)

    def test_makes_keys_and_publishes_with_them(self):
        secret = self.make_keys()
        self.assertEqual(
            set(secret), {"TEST_UPDATE_KEY", "TEST_ANDROID_KEY", "TEST_ANDROID_PASSWORD"})
        # As if they were made on Windows.
        secret["TEST_UPDATE_KEY"] = secret["TEST_UPDATE_KEY"].replace("\n", "\r\n")
        before = [self.release(f"0.3.0-test.{number}") for number in (9, 8, 7, 6, 5, 10**4)][:5]
        stable = [self.release("0.2.0", False), self.release("0.2.1-test.1", False),
                  self.release("0.2.9-rc.1")]
        change = {
            "commits": [{"commit": {"message": "First (#1)\n\nMore"}},
                        {"commit": {"message": "Second (#2)"}}],
            "files": [{"filename": "server/src/main.rs"}],
        }
        done = self.publish(10, before + stable, change, **secret)
        self.assertEqual(done.returncode, 0, done.stderr)
        out = self.home / "out"
        self.assertEqual(
            (out / "notes.md").read_text(),
            "Update your server too, or some of this may not work. "
            "The server last changed in 0.3.0-test.10.\n\n"
            "### New\n\n- Watch shares.\n\n"
            "### All changes\n\n- Second (#2)\n- First (#1)\n")
        listed = json.loads((out / "null9-update.json").read_text())
        self.assertEqual(listed["version"], "0.3.0-test.10")
        for file in listed["files"]:
            content = (out / file["name"]).read_bytes()
            self.assertEqual(file["sha256"], hashlib.sha256(content).hexdigest())
        subprocess.run(
            ["minisign", "-V", "-p", self.home / "repo/app/release-keys/test.pub", "-m",
             out / "null9-update.json"], check=True, capture_output=True)
        self.assertEqual([file["name"] for file in listed["files"]], list(FILES))
        for name in ("null9-android.apk", "null9-android-arm64.apk"):
            shown = subprocess.run(
                ["apksigner", "verify", "--print-certs", out / name],
                check=True, capture_output=True, text=True).stdout
            self.assertIn("CN=Null9 test", shown)
        (create,) = self.calls("release", "create")
        self.assertIn("--prerelease", create)
        self.assertEqual(create[2], "0.3.0-test.10")
        # Only the oldest test version goes, and nothing with another name or mark.
        self.assertEqual([call[2] for call in self.calls("release", "delete")], ["0.3.0-test.5"])
        self.assertEqual(list((self.home / "tmp").iterdir()), [], "a key was left behind")

    def test_publishes_nothing_while_a_file_is_missing(self):
        secret = self.make_keys()
        for name in FILES:
            file = self.built / name
            away = file.rename(self.home / name)
            self.assertNotEqual(self.publish(1, [], **secret).returncode, 0, name)
            away.rename(file)
        self.assertEqual(self.calls("release"), [])

    def test_never_publishes_an_older_one(self):
        secret = self.make_keys()
        for number in (8, 9):
            done = self.publish(number, [self.release("0.3.0-test.9")], **secret)
            self.assertIn("already out", done.stderr)
        self.assertEqual(self.calls("release"), [])

    def test_refuses_a_key_that_the_app_does_not_have(self):
        secret = self.make_keys()
        shutil.rmtree(self.home / "secrets")
        self.set_state({self.rules: {"branch_policies": [{"name": "main", "type": "branch"}]}})
        self.make_keys()
        done = self.publish(1, [], **secret)
        self.assertNotEqual(done.returncode, 0)
        self.assertEqual(self.calls("release"), [])

    def test_says_when_a_secret_is_missing(self):
        done = self.publish(1, [])
        self.assertIn("The secret TEST_UPDATE_KEY is missing", done.stderr)

    def test_makes_no_key_while_another_branch_could_use_it(self):
        for rule in ({"name": "*", "type": "branch"}, {"name": "main", "type": "tag"}):
            self.set_state({self.rules: {"branch_policies": [rule]}})
            done = self.run_script("make_test_keys.py", "versions")
            self.assertIn("open to more than main", done.stderr)
        self.assertEqual(self.calls("secret"), [])

    def test_replaces_no_keys_by_mistake(self):
        for arguments in ([], ["f-droid"], ["versions", "fdroid"], ["--replace"], ["fdroid", "-replace"]):
            done = self.run_script("make_test_keys.py", *arguments)
            self.assertNotEqual(done.returncode, 0)
            self.assertIn("make_test_keys.py versions", done.stderr)
        self.assertFalse((self.home / "calls").exists(), "it asked GitHub for something")
        secret = self.make_keys()
        kept = self.home / "secrets"
        for kind, name in (("versions", "TEST_ANDROID_KEY"), ("fdroid", "TEST_FDROID_KEY")):
            if kind == "fdroid":
                # The other kind of key doesn't stand in its way.
                self.assertEqual(self.run_script("make_test_keys.py", kind).returncode, 0)
            before = {file.name: file.read_text() for file in kept.iterdir()}
            done = self.run_script("make_test_keys.py", kind)
            self.assertNotEqual(done.returncode, 0)
            self.assertIn("No key was changed. GitHub already has", done.stderr)
            self.assertIn(name, done.stderr)
            self.assertEqual({file.name: file.read_text() for file in kept.iterdir()}, before)
        done = self.run_script("make_test_keys.py", "fdroid", "--replace")
        self.assertEqual(done.returncode, 0, done.stderr)
        after = {file.name: file.read_text() for file in kept.iterdir()}
        self.assertNotEqual(after["TEST_FDROID_KEY"], before["TEST_FDROID_KEY"])
        self.assertEqual({name: after[name] for name in secret}, secret)

    def test_goes_on_saying_when_the_server_changed(self):
        def notes(number, file, before):
            change = {"commits": [{"commit": {"message": "A"}}], "files": [{"filename": file}]}
            return test_builds.notes(f"0.3.0-test.{number}", change, before)
        self.assertNotIn("server", notes(2, "app/pubspec.yaml", "- A\n"))
        third = notes(3, "deploy/setup.sh", "- A\n")
        self.assertTrue(third.startswith("Update your server too"))
        self.assertIn("changed in 0.3.0-test.3.\n", third)
        fourth = notes(4, "app/pubspec.yaml", third)
        self.assertIn("changed in 0.3.0-test.3. If", fourth)
        self.assertIn("changed in 0.3.0-test.5.\n", notes(5, "server/Cargo.toml", fourth))

    def test_lists_only_what_the_patch_notes_gained(self):
        old = ("# Patch notes\n\n## 0.3.0 - Not released yet\n\n### New\n\n- Share a screen from\n"
               "  Windows or Linux. It has no sound yet.\n- Search.\n\n### Known problems\n\n- Slow.\n")
        new = old.replace(" It has no sound yet.", "").replace("- Search.", "- Draw on\n  a screen.\n- Search.")
        new = new.replace("- Slow.", "- Slow.\n- No calls on a train.")
        self.assertEqual(test_builds.new_items(old, new), {
            "New": ["Draw on a screen."], "Known problems": ["No calls on a train."]})
        self.assertEqual(test_builds.new_items(old, old.replace("Not released yet", "2027-01-31")), {})

    def test_refuses_to_go_on_without_notes(self):
        for command in (["stamp", "57"], ["publish", "57", self.built]):
            done = self.run_script("test_builds.py", *command, GITHUB_SHA=COMMIT)
            self.assertIn("NOTES is empty", done.stderr)
        self.assertIn("version: 0.3.0+2", (self.home / "repo/app/pubspec.yaml").read_text())

    def test_names_the_next_version(self):
        def name(heading, version="0.3.0", number="57"):
            return test_builds.next_version(
                f"version: {version}+2\n", f"# Patch notes\n\n## {version} - {heading}\n", number)
        self.assertEqual(name("Not released yet"), "0.3.0-test.57")
        self.assertEqual(name("2027-01-31"), "0.3.1-test.57")
        self.assertEqual(name("2027-01-31", "0.9.9"), "0.9.10-test.57")
        for bad in ("0", "100000"):
            with self.assertRaises(version.VersionError):
                name("Not released yet", number=bad)

    def test_stamps_the_app_as_the_updater_reads_it(self):
        name, pubspec, changelog = test_builds.stamped(
            "name: null9\nversion: 0.3.0+2\n",
            "# Patch notes\n\n## 0.3.0 - Not released yet\n\n- A.\n", "57", "2026-12-27", "### New\n\n- B.\n")
        self.assertEqual(pubspec, "name: null9\nversion: 0.3.0-test.57+57\n")
        self.assertTrue(changelog.startswith(
            "# Patch notes\n\n## 0.3.0-test.57 - 2026-12-27\n\n### New\n\n- B.\n\nThis is a test version."))
        self.assertTrue(changelog.endswith("\n\n## 0.3.0 - Not released yet\n\n- A.\n"))

    def test_a_release_can_never_be_stamped(self):
        """sign.py takes only stable names, so a test build can't become a release."""
        self.assertIsNone(sign.TAG.fullmatch("0.3.0-test.57"))
        self.assertIsNone(test_builds.TEST.fullmatch("0.3.0"))


class SmallLinuxTest(unittest.TestCase):
    def test_holds_the_same_as_the_large_one(self):
        small, large = BUILT / "null9-linux-x64.tar.xz", BUILT / "null9-linux-x64.tar.gz"
        self.assertLess(small.stat().st_size, large.stat().st_size * 0.9)
        with lzma.open(small) as one, gzip.open(large) as other:
            while part := one.read(1 << 20):
                self.assertEqual(part, other.read(len(part)))
            self.assertEqual(other.read(1), b"")


class SmallAndroidTest(unittest.TestCase):
    """The file for most phones is the large one without what other processors need."""

    large, small = "null9-android.apk", "null9-android-arm64.apk"

    def contents(self, name):
        with zipfile.ZipFile(BUILT / name) as file:
            return {entry.filename: entry.CRC for entry in file.infolist()
                    if not entry.filename.startswith("META-INF/")}

    def test_holds_the_same_app_for_one_processor(self):
        large, small = self.contents(self.large), self.contents(self.small)
        self.assertEqual(
            {name.split("/")[1] for name in small if name.startswith("lib/")}, {"arm64-v8a"})
        self.assertEqual(small, {
            name: content for name, content in large.items()
            if not name.startswith("lib/") or name.startswith("lib/arm64-v8a/")})
        self.assertLess((BUILT / self.small).stat().st_size, (BUILT / self.large).stat().st_size / 2)

    def test_can_be_installed(self):
        """Android refuses a file whose list of contents is packed or starts at an odd place."""
        with zipfile.ZipFile(BUILT / self.small) as file, open(BUILT / self.small, "rb") as raw:
            self.assertEqual(file.getinfo("resources.arsc").compress_type, zipfile.ZIP_STORED)
            for entry in file.infolist():
                if entry.compress_type == zipfile.ZIP_STORED and not entry.is_dir():
                    raw.seek(entry.header_offset + 26)
                    start = entry.header_offset + 30 + sum(
                        int.from_bytes(raw.read(2), "little") for _ in range(2))
                    self.assertEqual(start % 4, 0, entry.filename)

    def test_has_the_same_version(self):
        """Otherwise Android would refuse to go from one to the other."""
        def about(name):
            shown = subprocess.run(
                ["aapt", "dump", "badging", BUILT / name],
                check=True, capture_output=True, text=True).stdout
            return shown.splitlines()[0]
        self.assertIn("versionCode='", about(self.small))
        self.assertEqual(about(self.small), about(self.large))

    def test_refuses_a_file_without_that_processor(self):
        with tempfile.TemporaryDirectory() as folder:
            file = Path(folder) / "app.apk"
            with zipfile.ZipFile(file, "w") as other:
                other.writestr("lib/x86_64/libapp.so", "x")
            done = subprocess.run(
                [sys.executable, "-I", HERE / "small_android.py", file, Path(folder) / "small.apk"],
                capture_output=True, text=True)
            self.assertNotEqual(done.returncode, 0)
            self.assertIn("arm64-v8a", done.stderr)
            self.assertFalse((Path(folder) / "small.apk").exists())


class FdroidTest(WithTestKeys):
    """Makes the key as the owner does, publishes a version, and makes the list from it."""

    def setUp(self):
        super().setUp()
        (self.home / "repo/app/icon").mkdir()
        shutil.copy(HERE.parent / "app/icon/null9-1024.png", self.home / "repo/app/icon")
        # The file that was built says its own version, and a test version carries a test name.
        shown = subprocess.run(
            ["aapt", "dump", "badging", self.built / "null9-android.apk"],
            check=True, capture_output=True, text=True).stdout
        self.named = re.search(r"versionName='([^']+)'", shown)[1]
        self.code = int(re.search(r"versionCode='(\d+)'", shown)[1])
        self.tag = self.named if "-test." in self.named else "0.3.0-test.10"
        # A build of main has a stable name, so the tool that reads it says the test name here.
        self.pretend_aapt(self.tag)

    def pretend_aapt(self, tag):
        file = self.home / "bin/aapt"
        file.write_text(f"""#!/bin/sh
{shutil.which("aapt")} "$@" | sed "1s/versionName='[^']*'/versionName='{tag}'/"
""")
        file.chmod(0o755)

    def make_list(self, **changed):
        release = {"published_at": "2027-01-01T10:00:00Z", **self.release(self.tag)}
        self.set_state({"releases?per_page=100": [release, self.release("0.2.0", False)]})
        site = self.home / "site"
        shutil.rmtree(site, ignore_errors=True)
        done = self.run_script("fdroid_list.py", site, **{**self.secret, **changed})
        return done, site / "fdroid/repo"

    def prepare(self):
        """Keys, and a release that is signed with them as test_builds.py does."""
        self.secret = self.make_keys()
        done = self.run_script("make_test_keys.py", "fdroid")
        self.assertEqual(done.returncode, 0, done.stderr)
        self.fingerprint = done.stdout.splitlines()[-1]
        (self.home / "repo/release/fdroid-test.sha256").write_text(self.fingerprint + "\n")
        made = {file.name: file.read_text() for file in (self.home / "secrets").iterdir()}
        self.assertEqual(set(made) - set(self.secret), {"TEST_FDROID_KEY", "TEST_FDROID_PASSWORD"})
        # The keys of the versions stay as they were.
        self.assertEqual({name: made[name] for name in self.secret}, self.secret)
        self.assertEqual(list((self.home / "tmp").iterdir()), [], "a key was left behind")
        signer = """
import os, sys
from pathlib import Path
sys.path.insert(0, sys.argv[1])
import test_builds
test_builds.sign_files(Path(sys.argv[2]), sys.argv[3], Path(sys.argv[4]))
"""
        keys = self.home / "keys"
        keys.mkdir()
        self.released = self.home / "released" / self.tag
        self.released.parent.mkdir()
        shutil.copytree(self.built, self.released)
        subprocess.run(
            [sys.executable, "-I", "-c", signer, self.home / "repo/release", self.released, self.tag, keys],
            env={**os.environ, **self.secret}, check=True, capture_output=True)
        self.secret = made

    def test_the_list_leads_to_the_file_of_the_release(self):
        self.prepare()
        done, repo = self.make_list()
        self.assertEqual(done.returncode, 0, done.stderr)
        shown = subprocess.run(
            ["keytool", "-printcert", "-jarfile", repo / "entry.jar"],
            check=True, capture_output=True, text=True).stdout
        self.assertIn(self.fingerprint.upper(), shown.replace(":", ""))
        with zipfile.ZipFile(repo / "entry.jar") as jar:
            self.assertEqual(jar.read("entry.json"), (repo / "entry.json").read_bytes())
            # F-Droid refuses the older kinds of hash.
            self.assertIn(b"SHA-256-Digest", jar.read("META-INF/MANIFEST.MF"))
            self.assertNotIn(b"SHA1", jar.read("META-INF/MANIFEST.MF"))
        entry = json.loads((repo / "entry.json").read_text())
        index = (repo / "index-v2.json").read_bytes()
        self.assertEqual(entry["index"]["sha256"], hashlib.sha256(index).hexdigest())
        index = json.loads(index)
        self.assertEqual(index["repo"]["name"]["en-US"], "Null9 test versions")
        self.assertIn("less protected", index["repo"]["description"]["en-US"])
        listed = index["packages"]["io.github.sinoffate.null9"]
        shown = subprocess.run(
            ["aapt", "dump", "badging", self.released / "null9-android.apk"],
            check=True, capture_output=True, text=True).stdout
        self.assertIn(f"application-label:'{listed['metadata']['name']['en-US']}'\n", shown)
        ((digest, version),) = listed["versions"].items()
        app = (self.released / "null9-android.apk").read_bytes()
        self.assertEqual(digest, hashlib.sha256(app).hexdigest())
        self.assertEqual((repo / version["file"]["name"].lstrip("/")).read_bytes(), app)
        manifest = version["manifest"]
        self.assertEqual((manifest["versionName"], manifest["versionCode"]), (self.tag, self.code))
        self.assertIn("arm64-v8a", manifest["nativecode"])
        self.assertIn({"name": "android.permission.BLUETOOTH", "maxSdkVersion": 30},
                      manifest["usesPermission"])
        # Otherwise F-Droid would hide the app on devices without it, where it works.
        self.assertEqual(manifest["features"], [])
        text = (repo / "index.html").read_text()
        self.assertIn(
            "fdroidrepos://sinoffate.github.io/null9/fdroid/repo?fingerprint="
            + self.fingerprint.upper(), text)
        self.assertEqual(list((self.home / "tmp").iterdir()), [], "a key was left behind")

    def test_refuses_what_the_release_did_not_sign(self):
        self.prepare()
        app = self.released / "null9-android.apk"
        real = app.read_bytes()
        app.write_bytes(real + b"more")
        done, _ = self.make_list()
        self.assertIn("is not the one that was signed", done.stderr)
        app.write_bytes(real)
        update_list = self.released / "null9-update.json"
        text = update_list.read_text()
        update_list.write_text(text.replace('"format": 1', '"format": 2'))
        done, _ = self.make_list()
        self.assertIn("minisign failed", done.stderr)
        update_list.write_text(text)
        # A version that says another name inside, as an older one would.
        self.pretend_aapt("0.0.1-test.1")
        done, _ = self.make_list()
        self.assertIn("another name or version", done.stderr)

    def test_refuses_an_older_release_under_a_new_name(self):
        self.prepare()
        old, self.tag = self.tag, "9.0.0-test.99"
        shutil.copytree(self.released, self.home / "released" / self.tag)
        self.pretend_aapt(self.tag)
        done, _ = self.make_list()
        self.assertIn("is for another version", done.stderr)
        self.assertNotEqual(old, self.tag)

    def test_refuses_another_key_than_the_one_in_the_guide(self):
        self.prepare()
        (self.home / "repo/release/fdroid-test.sha256").write_text("0" * 64 + "\n")
        done, _ = self.make_list()
        self.assertIn("The key in GitHub is not the one", done.stderr)
        done, _ = self.make_list(TEST_FDROID_KEY="")
        self.assertIn("The secret TEST_FDROID_KEY is missing", done.stderr)


class FdroidGuideTest(unittest.TestCase):
    def test_the_guide_has_the_fingerprint_that_the_job_demands(self):
        fingerprint = (HERE / "fdroid-test.sha256").read_text().strip().upper()
        guide = (HERE.parent / "docs/installing.md").read_text()
        self.assertIn(f"{fdroid_list.ADDRESS}?fingerprint={fingerprint}", guide)
        self.assertIn(fingerprint, re.sub(r"\s", "", guide).split("fingerprintis")[1])


class VersionTest(unittest.TestCase):
    changelog = "# Patch notes\n\n## 0.3.0 - 2027-01-02\n\n### New\n\n- A.\n\n## 0.2.0 - 2026-12-30\n\n- B.\n"

    def check(self, tag, build=7, previous=None, changelog=None):
        old = f"name: null9\nversion: {previous}\n" if previous else None
        return version.check(
            tag, f"name: null9\nversion: 0.3.0+{build}\n", changelog or self.changelog, old)

    def test_prints_only_that_versions_notes(self):
        self.assertEqual(self.check("0.3.0"), "### New\n\n- A.\n")
        self.assertEqual(self.check("0.3.0", previous="0.2.0+6"), "### New\n\n- A.\n")

    def test_refuses(self):
        unreleased = self.changelog.replace("2027-01-02", "Test version, not released yet")
        cases = (
            ("says 0.3.0", ("0.4.0",), {}),
            ("three numbers", ("v0.3.0",), {}),
            ("three numbers", ("0.3.0\n",), {}),
            ("build number", ("0.3.0",), {"previous": "0.2.0+7"}),
            ("not higher", ("0.3.0",), {"previous": "0.10.0+6"}),
            ("not higher", ("0.3.0",), {"previous": "0.3.0+6"}),
            ("Give 0.3.0 a date", ("0.3.0",), {"changelog": unreleased}),
            ("no entry", ("0.3.0",), {"changelog": "# Patch notes\n"}),
        )
        for words, arguments, options in cases:
            with self.subTest(words), self.assertRaisesRegex(version.VersionError, words):
                self.check(*arguments, **options)


if __name__ == "__main__":
    given = Path(sys.argv.pop(1)).resolve()
    with tempfile.TemporaryDirectory() as folder:
        BUILT = Path(folder)
        for file in FILES:
            source = "app-release.apk" if file == sign.ANDROID else file
            shutil.copy(given / source, BUILT / file)
        unittest.main(verbosity=2)
