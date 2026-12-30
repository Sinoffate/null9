"""Claude Code hook: lets one exact command post a finished review on a pull request.

It prints "allow" for that command and prints nothing for everything else. Printing
nothing leaves the decision to Claude Code's normal permission check, so when in doubt,
or after any error, this stays silent. It never blocks a command either.
"""

import json
import os
import re
import stat
import sys

FOLDER = "/tmp/null9-reviews"
# GitHub takes no longer comment.
MOST_BYTES = 65536
OPENING = re.compile(
    r"(Review by|Independent review for|Pre-review for) (security-engineer|qc-reviewer)(?![\w-])"
)
# Catches a slip. It can't find every secret.
SECRET = re.compile(
    r"(gh[a-z]|github_pat)_[A-Za-z0-9_]{20}|sk-ant-[A-Za-z0-9_-]{20}|-----BEGIN [A-Z ]*PRIVATE KEY"
)
# What a Bash call may carry besides the command. Any other option may change how it runs.
HARMLESS = {"command", "description", "timeout"}


def file_named_by(command, folder):
    """The name of the review file, or None if this is not the one command.

    The whole text must match, so nothing can come before, after or in between. No
    character that the shell treats specially fits in the parts that may vary.
    """
    match = re.fullmatch(
        r"gh api repos/sinoffate/null9/issues/[1-9][0-9]{0,6}/comments"
        rf" -F body=@{re.escape(folder)}/([a-z0-9][a-z0-9-]{{0,99}}\.md)"
        r" --jq \.html_url",
        command,
    )
    return match and match[1]


def only_ours(info):
    return info.st_uid == os.geteuid() and not info.st_mode & (stat.S_IWGRP | stat.S_IWOTH)


def is_review(folder, name):
    if os.path.realpath(folder) != folder:
        return False
    folder_fd = os.open(folder, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    try:
        # Without O_NONBLOCK, opening a pipe would wait for a writer.
        file_fd = os.open(name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=folder_fd)
        with open(file_fd, "rb") as file:
            info = os.fstat(file_fd)
            if not (
                only_ours(os.fstat(folder_fd))
                and only_ours(info)
                and stat.S_ISREG(info.st_mode)
                # A second name could be a file from elsewhere.
                and info.st_nlink == 1
            ):
                return False
            data = file.read(MOST_BYTES + 1)
    finally:
        os.close(folder_fd)
    if len(data) > MOST_BYTES or b"\0" in data:
        return False
    text = data.decode("utf-8")
    return OPENING.match(text) is not None and SECRET.search(text) is None


def allows(event, folder=FOLDER):
    try:
        if event["hook_event_name"] != "PreToolUse" or event["tool_name"] != "Bash":
            return False
        options = event["tool_input"]
        if not HARMLESS.issuperset(options):
            return False
        name = file_named_by(options["command"], folder)
        return name is not None and is_review(folder, name)
    except (AttributeError, KeyError, OSError, TypeError, ValueError):
        return False


def main():
    try:
        event = json.load(sys.stdin.buffer)
    except (RecursionError, ValueError):
        return
    if allows(event):
        print(
            json.dumps(
                {
                    "hookSpecificOutput": {
                        "hookEventName": "PreToolUse",
                        "permissionDecision": "allow",
                        "permissionDecisionReason": "Posts a review from the review folder",
                    }
                }
            )
        )


if __name__ == "__main__":
    main()
