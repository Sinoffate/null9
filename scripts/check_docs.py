"""Check that relative links resolve and that agent files match docs/team.md."""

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


def main():
    errors = link_errors(ROOT, markdown_files(ROOT)) + agent_errors(ROOT)
    for error in errors:
        print(error)
    print(f"{len(errors)} problem(s) found")
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
