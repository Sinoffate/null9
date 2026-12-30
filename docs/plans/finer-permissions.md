# Finer permissions

Part of [step 4](../roadmap.md): control as fine as TeamSpeak's, with named settings on top
of ranked roles. [Decision 0015](../decisions/0015-finer-permissions.md) has the rules.
Release 0.4.0 does not wait for it. Each task goes out in the next version once it merges.

**Done when:** a server can have a "Muted" role that works everywhere, a Channel Admin who
can do nothing outside one channel, and a moderator who can give timeouts of an hour at most.

## Tasks

| Task | Owner | Needs | Where |
| --- | --- | --- | --- |
| [#457](https://github.com/Sinoffate/null9/issues/457) Design the screens | `ux-engineer` | | `docs/design/` |
| [#458](https://github.com/Sinoffate/null9/issues/458) Split the broad permissions | `software-engineer` | [#457](https://github.com/Sinoffate/null9/issues/457) for the screens | `server/`, `app/lib/permissions/` |
| [#459](https://github.com/Sinoffate/null9/issues/459) Limits with numbers | `software-engineer` | [#458](https://github.com/Sinoffate/null9/issues/458) | The same, and files, bans and invites |
| [#460](https://github.com/Sinoffate/null9/issues/460) Always and never | `software-engineer` | [#458](https://github.com/Sinoffate/null9/issues/458) | `server/src/layers.rs`, `access.rs` |
| [#461](https://github.com/Sinoffate/null9/issues/461) Roles in one channel or group | `software-engineer` | [#458](https://github.com/Sinoffate/null9/issues/458) | `access.rs`, `roles.rs`, `voice.rs` |
| [#462](https://github.com/Sinoffate/null9/issues/462) Who can act, and who can hand out | `software-engineer` | [#461](https://github.com/Sinoffate/null9/issues/461) | `access.rs`, `roles.rs`, `invites.rs` |

`security-engineer` reviews decision 0015 before any server work starts, and then each pull
request.

## Order

The design and the server part of the split can start together. The rest goes one at a
time, in the order above, because nearly all of it changes `server/src/access.rs`.

## What needs care

- **Older apps.** People update at different times. An app that does not know a new setting
  must keep it when it saves something else.
- **Speed.** Permissions are worked out for nearly every request, and once a second for
  everyone in a call. New settings are loaded together with the roles, not one by one.

## Out of scope

Channel passwords, power numbers, and slow mode, which is part of the
[moderation tools](moderation.md).
