"""Check that a release tag fits the app's version, and print that version's notes."""

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TAG = re.compile(r"(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)")


class VersionError(Exception):
    pass


def app_version(pubspec):
    """The version and build number, such as ("0.3.0", 7) for "version: 0.3.0+7"."""
    found = re.search(rf"^version: ({TAG.pattern})\+(\d+)$", pubspec, re.MULTILINE)
    if not found:
        raise VersionError("app/pubspec.yaml needs a version such as 0.3.0+7")
    return found[1], int(found[5])


def notes(changelog, version):
    """The changelog entry for one version, without its heading."""
    entries = re.split(r"^## ", changelog, flags=re.MULTILINE)[1:]
    for entry in entries:
        heading, _, body = entry.partition("\n")
        if heading.split(" ")[0] != version:
            continue
        if "not released" in heading.lower():
            raise VersionError(f'app/CHANGELOG.md still says "{heading}". Give {version} a date.')
        if not body.strip():
            raise VersionError(f"The entry for {version} in app/CHANGELOG.md is empty.")
        return body.strip() + "\n"
    raise VersionError(f"app/CHANGELOG.md has no entry for {version}.")


def check(tag, pubspec, changelog, previous_pubspec=None):
    if not TAG.fullmatch(tag):
        raise VersionError(f"A release tag is three numbers, such as 0.3.0, not {tag}.")
    version, build = app_version(pubspec)
    if tag != version:
        raise VersionError(f"The tag is {tag}, but app/pubspec.yaml says {version}.")
    if previous_pubspec is not None:
        old_version, old_build = app_version(previous_pubspec)
        if [int(n) for n in version.split(".")] <= [int(n) for n in old_version.split(".")]:
            raise VersionError(f"{version} is not higher than the last release, {old_version}.")
        if build <= old_build:
            raise VersionError(
                f"The build number after the plus must be higher than {old_build}, or "
                "Android refuses the update."
            )
    return notes(changelog, version)


def main(tag, previous=None):
    print(
        check(
            tag,
            (ROOT / "app/pubspec.yaml").read_text(encoding="utf-8"),
            (ROOT / "app/CHANGELOG.md").read_text(encoding="utf-8"),
            Path(previous).read_text(encoding="utf-8") if previous else None,
        ),
        end="",
    )


if __name__ == "__main__":
    try:
        main(*sys.argv[1:])
    except VersionError as error:
        sys.exit(f"::error::{error}")
