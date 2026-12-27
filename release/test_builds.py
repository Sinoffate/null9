"""Name, sign and publish the test versions that main gets. See docs/decisions/0009.

  python3 -I release/test_builds.py stamp 57         in the build, before the app is built
  python3 -I release/test_builds.py publish 57 DIR   afterwards, with the three files in DIR
"""

import base64
import datetime
import os
import re
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))

import sign  # noqa: E402
import version as versions  # noqa: E402

ROOT = HERE.parent
# Exactly this and nothing around it, because what matches can be deleted.
TEST = re.compile(r"(\d{1,5})\.(\d{1,5})\.(\d{1,5})-test\.(\d{1,5})", re.ASCII)
KEEP = 5
SERVER = "The server last changed in "
# GitHub lists at most this many files of a comparison.
MOST_FILES = 300


def next_version(pubspec, changelog, number):
    """0.3.0-test.57 before 0.3.0 is out, and 0.3.1-test.57 after it."""
    app, _ = versions.app_version(pubspec)
    heading = re.search(rf"^## {re.escape(app)}(?: .*)?$", changelog, re.MULTILINE)
    if not heading:
        raise versions.VersionError(f"app/CHANGELOG.md has no entry for {app}.")
    if "not released" not in heading[0].lower():
        major, minor, patch = app.split(".")
        app = f"{major}.{minor}.{int(patch) + 1}"
    name = f"{app}-test.{int(number)}"
    if not TEST.fullmatch(name) or int(number) < 1:
        raise versions.VersionError(f"{number} can't be the number of a test version.")
    return name


def stamped(pubspec, changelog, number, today):
    """Both files as the app of this test version carries them."""
    name = next_version(pubspec, changelog, number)
    pubspec = re.sub(r"^version: .*$", f"version: {name}+{int(number)}", pubspec, flags=re.MULTILINE)
    entry = (
        f"## {name} - {today}\n\n"
        "A test version, made from the newest changes. What is new since the last stable version "
        "is below.\n\n"
    )
    first = changelog.index("\n## ") + 1
    return name, pubspec, changelog[:first] + entry + changelog[first:]


def read(path):
    return (ROOT / path).read_text(encoding="utf-8")


def stamp(number):
    today = datetime.datetime.now(datetime.timezone.utc).date().isoformat()
    name, pubspec, changelog = stamped(
        read("app/pubspec.yaml"), read("app/CHANGELOG.md"), number, today)
    for path, text in (("app/pubspec.yaml", pubspec), ("app/CHANGELOG.md", changelog)):
        (ROOT / path).write_text(text, encoding="utf-8", newline="\n")
    print(name)


def order(tag):
    return tuple(map(int, TEST.fullmatch(tag).groups()))


def published(releases):
    """The tags of the test versions that are out, newest first."""
    tags = [
        release["tag_name"] for release in releases
        if release["prerelease"] and not release["draft"] and TEST.fullmatch(release["tag_name"])
    ]
    return sorted(tags, key=order, reverse=True)


def notes(name, change, before=""):
    """What changed since the test version before, whose own notes are before.

    Without a change, there was no version before.
    """
    if change is None:
        return "- The first test version that the app can install by itself.\n"
    titles = [
        sign.printable(commit["commit"]["message"].splitlines()[0]) for commit in change["commits"]
    ]
    files = change.get("files") or []
    lines = [f"- {title}" for title in reversed(titles)] or ["- Nothing in the app."]
    # An app can need what only a newer server has. The line stays in later versions, for
    # people who skip some.
    changed = re.search(re.escape(SERVER) + rf"({TEST.pattern})\.", before or "", re.ASCII)
    since = changed and changed[1]
    if len(files) >= MOST_FILES or any(
        file["filename"].startswith(("server/", "deploy/")) for file in files
    ):
        since = name
    if since:
        lines += ["", f"{SERVER}{since}. If yours is from before that, update it too, or some of "
                  "this may not work."]
    return "\n".join(lines) + "\n"


def from_secret(name):
    value = os.environ.get(name)
    if not value:
        raise sign.Refused(f"The secret {name} is missing. docs/releasing.md says how to make it.")
    return value


def sign_files(folder, name, keys):
    """Sign with the test keys. The private halves are only in the folder keys meanwhile."""
    update_key = keys / "test.key"
    update_key.write_text(from_secret("TEST_UPDATE_KEY").replace("\r", ""), encoding="utf-8", newline="\n")
    android_key = keys / "test.p12"
    android_key.write_bytes(base64.b64decode(from_secret("TEST_ANDROID_KEY")))
    from_secret("TEST_ANDROID_PASSWORD")
    signed = folder / "signed.apk"
    sign.run(
        "apksigner", "sign", "--ks", android_key, "--ks-key-alias", "null9",
        "--ks-pass", "env:TEST_ANDROID_PASSWORD", "--v4-signing-enabled", "false",
        "--out", signed, folder / sign.ANDROID,
    )
    signed.replace(folder / sign.ANDROID)
    sign.write_list(folder, name)
    # Also checks that the app holds the public half.
    sign.sign_list(folder, name, update_key, [read("app/release-keys/test.pub")])


def publish(number, folder):
    commit = os.environ["GITHUB_SHA"]
    if not re.fullmatch(r"[0-9a-f]{40}", commit):
        raise sign.Refused("GITHUB_SHA is not a commit.")
    name = next_version(read("app/pubspec.yaml"), read("app/CHANGELOG.md"), number)
    before = published(sign.api("releases?per_page=100"))
    if before and order(before[0]) >= order(name):
        raise sign.Refused(f"{before[0]} is already out, so {name} would be older.")
    change = sign.api(f"compare/{before[0]}...{commit}") if before else None
    said = sign.api(f"releases/tags/{before[0]}")["body"] if before else ""
    with tempfile.TemporaryDirectory() as keys:
        sign_files(folder, name, Path(keys))
        text = Path(keys) / "notes.md"
        text.write_text(notes(name, change, said), encoding="utf-8")
        # It stays a draft until all files are there.
        sign.run(
            "gh", "release", "create", name, "-R", sign.REPO, "--prerelease", "--latest=false",
            "--target", commit, "--title", f"Null9 {name}", "--notes-file", text,
            *(folder / file for file in (*sign.FILES.values(), sign.LIST, sign.SIGNATURE)),
        )
    for old in [name, *before][KEEP:]:
        sign.run("gh", "release", "delete", old, "-R", sign.REPO, "--cleanup-tag", "--yes")
    print(f"{name} is out.")


if __name__ == "__main__":
    try:
        match sys.argv[1:]:
            case ["stamp", number]:
                stamp(number)
            case ["publish", number, folder]:
                publish(number, Path(folder))
            case _:
                sys.exit(__doc__)
    except (sign.Refused, versions.VersionError) as error:
        sys.exit(f"::error::{error}")
