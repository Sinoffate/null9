# Contributing

Null9 is at an early stage and is built largely by AI agents, which also review
pull requests.

If you are not on the team, ideas and bug reports are welcome as issues. Null9 has
no licence yet, so we cannot accept outside code until one is chosen. After that,
the project owner must agree to an outside change before it is built or merged.

## Making a change

1. Start from an issue with a "done when" line. Team members can ask
   `planner` to scope one.
2. Branch from `main`. Name the branch with the release it is for and the feature,
   such as `0.2.0-voice-reconnect`. [docs/team.md](docs/team.md) lists the releases.
3. Keep the pull request to one purpose. Add tests for any change in behaviour, and a
   line in the [patch notes](app/CHANGELOG.md) if people will notice it in the app.
4. Run the checks listed in [CLAUDE.md](CLAUDE.md).
5. Open a pull request and fill in the template.
6. A security engineer and a QC reviewer review every pull request.
7. The QC reviewer merges once the conditions under "Merging" in
   [docs/team.md](docs/team.md) are met.

## Updating pinned tools

Dependabot opens weekly pull requests for the GitHub Actions in
`.github/workflows/` and the server images in `deploy/compose.yaml`. Keep the
version comment on the same line as an action's commit hash, or Dependabot will not
update the comment. These pull requests get the normal reviews.

Dependabot does not see these tools, so update them by hand:

| Tool | Pinned in |
| --- | --- |
| `markdownlint-cli2` | `.github/workflows/checks.yml` and `CLAUDE.md` (change both together) |
| `gitleaks` | `.github/workflows/checks.yml` |
| `livekit-cli` | `deploy/test.sh` |

## Security problems

Report a security problem privately, as described in [SECURITY.md](SECURITY.md).
