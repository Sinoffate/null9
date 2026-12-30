# Moderation and admin tools

Tools for servers where people no longer all know each other. The project owner approved
the five stages and their order on 2026-12-30. Neither 0.4.0 nor 0.5.0 waits for them.

**Done when:** one moderator can stop a raid and clean up after it within five minutes,
every report gets an outcome, and a host can suspend an account without typing a command.

## Tasks

| Stage | Task | Owner | Needs |
| --- | --- | --- | --- |
| Before | [#512](https://github.com/Sinoffate/null9/issues/512) Security and privacy of the design | `security-engineer` | |
| Before | [#513](https://github.com/Sinoffate/null9/issues/513) Design the screens | `ux-engineer` | |
| 1. Act fast | [#515](https://github.com/Sinoffate/null9/issues/515) Pause joining and writing (lockdown) | `software-engineer` | [#512](https://github.com/Sinoffate/null9/issues/512), [#513](https://github.com/Sinoffate/null9/issues/513) |
| 1. Act fast | [#517](https://github.com/Sinoffate/null9/issues/517) Slow mode | `software-engineer` | [#513](https://github.com/Sinoffate/null9/issues/513) |
| 1. Act fast | [#514](https://github.com/Sinoffate/null9/issues/514) Delete messages with a ban, and act on several at once | `software-engineer` | [#512](https://github.com/Sinoffate/null9/issues/512), [#513](https://github.com/Sinoffate/null9/issues/513) |
| 1. Act fast | [#459](https://github.com/Sinoffate/null9/issues/459) Bans that end by themselves | `software-engineer` | [Finer permissions](finer-permissions.md) |
| 2. Reports | [#171](https://github.com/Sinoffate/null9/issues/171) Report messages, files and people | `software-engineer` | [#512](https://github.com/Sinoffate/null9/issues/512), [#513](https://github.com/Sinoffate/null9/issues/513) |
| 3. History | [#518](https://github.com/Sinoffate/null9/issues/518) A person's history, warnings and notes | `software-engineer` | [#171](https://github.com/Sinoffate/null9/issues/171) |
| 4. Rules | [#519](https://github.com/Sinoffate/null9/issues/519) Automatic rules for messages | `software-engineer` | [#171](https://github.com/Sinoffate/null9/issues/171) |
| 4. Rules | [#520](https://github.com/Sinoffate/null9/issues/520) Checks for new members | `software-engineer` | [#512](https://github.com/Sinoffate/null9/issues/512), [#513](https://github.com/Sinoffate/null9/issues/513) |
| 5. Host | [#521](https://github.com/Sinoffate/null9/issues/521) A page for the host | `software-engineer` | [#171](https://github.com/Sinoffate/null9/issues/171) |

## Order

The two designs start together. Then stage 1 goes one task at a time, in the order of the
table: lockdown starts because it touches the chat least, and
[step 5](step-5-social.md) is changing the chat now. Reports can be built next to stage 1.
Stage 3 follows reports. Stages 4 and 5 come after it, and before the public release.

## Rules

- **The server decides.** The app only shows it. Apps of 0.4 have to keep working and show
  something readable when a message or a join is refused.
- **Rank holds everywhere.** Nobody acts on, or reads reports and notes about, someone at or
  above their own rank.
- **Every action is in the log,** without message text and without names in the details.
- **In the app,** what is visible stays behind the switch for 0.5.0 until 0.4.0 is tagged, and
  its patch notes go in [the same file](step-5-patch-notes.md).
- **Something new that is stored about a person** goes in [children's
  privacy](../childrens-privacy.md), with how long it stays.
- `qc-reviewer` gives out the numbers of permissions and database changes.

## Out of scope

- Listening to calls or reading private messages. The server can't, and that stays so.
- Bans by internet address. They hit whole households, are easy to get around, and the server
  would have to keep everyone's address. [#520](https://github.com/Sinoffate/null9/issues/520) is the answer to people who come back.
- Scores for people, scanning by an outside service, and ban lists shared between servers.
