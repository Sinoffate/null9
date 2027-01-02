"""Check that relative links resolve, that agent files match docs/team.md, and that
deploy/install.sh fits the guide and the release keys."""

import hashlib
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
LINK = re.compile(r"\[[^\]]*\]\(([^)\s]+)\)")
TEAM_ROW = re.compile(r"^\| `([a-z-]+)` \|", re.MULTILINE)


def markdown_files(root):
    listed = subprocess.run(
        ["git", "ls-files", "-z", "--cached", "--others", "--exclude-standard", "*.md"],
        cwd=root, check=True, capture_output=True, text=True,
    ).stdout
    return [root / name for name in listed.split("\0") if name and (root / name).exists()]


def link_errors(root, files):
    errors = []
    for file in files:
        for target in LINK.findall(file.read_text(encoding="utf-8")):
            if re.match(r"[a-z]+:|#", target):
                continue
            if not (file.parent / target.split("#")[0]).exists():
                errors.append(f"{file.relative_to(root)}: broken link to {target}")
    return errors


def agent_errors(root):
    errors = []
    names = set()
    for file in sorted((root / ".claude/agents").glob("*.md")):
        names.add(file.stem)
        parts = file.read_text(encoding="utf-8").split("---\n", 2)
        header = parts[1] if len(parts) == 3 and not parts[0] else ""
        if f"name: {file.stem}\n" not in header:
            errors.append(f"{file.name}: header must contain 'name: {file.stem}'")
        if not re.search(r"^description: \S", header, re.MULTILINE):
            errors.append(f"{file.name}: header needs a description")
    listed = set(TEAM_ROW.findall((root / "docs/team.md").read_text(encoding="utf-8")))
    errors += [f"docs/team.md: no row for agent {n}" for n in sorted(names - listed)]
    errors += [f".claude/agents: no file for {n}" for n in sorted(listed - names)]
    return errors


def install_errors(root):
    """People run install.sh as root, with the hash from the guide and the keys inside it."""
    errors = []
    script = (root / "deploy/install.sh").read_bytes()
    found = hashlib.sha256(script).hexdigest()
    guide = (root / "docs/self-hosting.md").read_text(encoding="utf-8")
    if re.findall(r'^echo "(\S*)  install\.sh" \| sha256sum -c ', guide, re.MULTILINE) != [found]:
        errors.append(f"docs/self-hosting.md: the hash of deploy/install.sh is {found}")
    lines = dict(re.findall(r'^(\w+)="?([^"\n]*)"?$', script.decode(), re.MULTILINE))
    for name in ("main", "backup", "test"):
        file = root / f"app/release-keys/{name}.pub"
        key = file.read_text(encoding="utf-8").split()[-1] if file.exists() else ""
        if lines.get(f"{name}_signer") != key:
            errors.append(f"deploy/install.sh: {name}_signer has to be '{key}', as in app/release-keys")
    # The newest entry of a version that is out has a date.
    notes = (root / "app/CHANGELOG.md").read_text(encoding="utf-8")
    released = re.search(r"^## \d+\.\d+\.\d+ - \d{4}-", notes, re.MULTILINE)
    channel = "stable" if released else "test"
    if lines.get("channel") != channel:
        errors.append(f'deploy/install.sh: the line has to be channel="{channel}". See docs/releasing.md')
    return errors


def main():
    errors = link_errors(ROOT, markdown_files(ROOT)) + agent_errors(ROOT) + install_errors(ROOT)
    for error in errors:
        print(error)
    print(f"{len(errors)} problem(s) found")
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
