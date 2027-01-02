#!/usr/bin/env python3
"""Check that nothing we publish can come from a cache of compiled code.

Only pull requests may take compiled code from a cache, and only main may put it there. Files
that a build checks by their hash, such as models, may be kept anywhere.
"""

import re
import sys
from pathlib import Path

WORKFLOWS = Path(__file__).resolve().parent.parent / ".github"
STEP = re.compile(r"^( *)- ", re.MULTILINE)
USES = re.compile(r"^ *(?:- )?uses: *[\"']?([^\s@\"']+)", re.MULTILINE)
CONDITION = re.compile(r"^ *(?:- )?if: *(.*)$", re.MULTILINE)
# Their builds refuse another file than the one with the hash in their source.
CHECKED = {"noise-model-", "person-models-", "flite-", "words-part-"}
READ = "github.event_name == 'pull_request'"
WRITE = "github.event_name == 'push' && github.ref == 'refs/heads/main'"


def errors_in(text):
    """Says what is wrong in one workflow."""
    text = re.sub(r"^ *#.*\n", "", text, flags=re.MULTILINE)
    starts = [match.start() for match in STEP.finditer(text)] + [len(text)]
    errors = []
    if re.search(r"restore-keys", text):
        errors.append("restore-keys would take a cache that was made of other files")
    for start, end in zip(starts, starts[1:]):
        step = text[start:end]
        uses = USES.search(step)
        # Actions that set up a language can keep what it compiled, too.
        if uses and re.search(r"^ *cache[\w-]*: *(?!false\b|[\"']?false\b)\S", step, re.MULTILINE):
            errors.append(f"{uses[1]} may not keep a cache of its own")
        if not uses or not re.search("cache", uses[1], re.IGNORECASE):
            continue
        key = re.search(r"^ *key: *(.*)$", step, re.MULTILINE)
        checked = key and key[1].split("${{")[0] in CHECKED and "target" not in step
        if uses[1] == "actions/cache" and checked:
            continue
        found = CONDITION.search(step)
        parts = found[1].strip() if found else ""
        allowed = "||" not in parts and {
            "actions/cache/restore": READ in parts
            or (WRITE in parts and re.search(r"^ *lookup-only: true$", step, re.MULTILINE)),
            "actions/cache/save": WRITE in parts,
        }.get(uses[1])
        if not allowed:
            errors.append(f"{uses[1]} may only read in pull requests and only write on main")
    return errors


def main():
    count = 0
    for file in sorted([*WORKFLOWS.rglob("*.yml"), *WORKFLOWS.rglob("*.yaml")]):
        for error in errors_in(file.read_text(encoding="utf-8")):
            print(f"{file.name}: {error}")
            count += 1
    print(f"{count} problem(s) found")
    return 1 if count else 0


if __name__ == "__main__":
    sys.exit(main())
