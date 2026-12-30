# Posting reviews without the permission check

`qc-reviewer` and `security-engineer` post each review as a comment on the pull request.
In auto mode, Claude Code sometimes blocks such a comment. This small Claude Code plugin
lets one exact command through:

```sh
gh api repos/sinoffate/null9/issues/<number>/comments -F body=@/tmp/null9-reviews/<name>.md --jq .html_url
```

Everything else goes through the normal permission check, as if the plugin were not there.
The plugin never blocks a command.

## What it checks

- The whole command is the one above. The number has digits only. The name has lower-case
  letters, digits and hyphens. Nothing may be added, not even a space.
- `/tmp/null9-reviews` is a real folder that only its owner can write to. Make it with
  `mkdir -m 700 /tmp/null9-reviews`.
- The file is a normal file in that folder, not a link, and at most 64 KB of text.
- The text starts with `Review by`, `Independent review for` or `Pre-review for`, then
  `security-engineer` or `qc-reviewer`.
- Nothing in the text looks like a GitHub or Claude token or a private key.

## What it can't do

- It can't tell who is posting. Any agent with the plugin can post a comment that says it is
  an approval, also on its own change. That the plugin let a comment through does not mean the
  right role approved. The rules under "Merging" in
  [docs/team.md](https://github.com/Sinoffate/null9/blob/main/docs/team.md#merging) say how
  `qc-reviewer` makes sure of that.
- It knows only a few kinds of secrets. The reviewer has to keep all of them out.
- It checks the file just before `gh` reads it. A program that is already running could change
  the file in between.
- It trusts the `gh` on the machine and its settings.

## Installing it

Only the project owner installs it, because it loosens a safety check. Cloud threads of a
project don't use the hooks and permission rules in a repository's `.claude/settings.json`,
so it has to be a plugin on the owner's account.

1. Make the zip from `main`:
   `git archive --format=zip -o review-comments.zip origin/main:scripts/review-comments`
2. On [claude.ai/customize/plugins](https://claude.ai/customize/plugins), choose **Add**, then
   **Upload plugin**, and pick the zip.
3. Start a new thread. Threads that are already running may not pick it up.

Upload the zip instead of adding this repository as a marketplace. The upload is a fixed
copy, so a later merge can't change what is allowed until the owner uploads it again.

To stop it, turn the plugin off on the same page.

## Testing it

`python3 -I scripts/test_review_comments.py` tries commands and files that must be refused.
It posts nothing.
