# Step 4: gaming voice

Release 0.4.0 matches what TeamSpeak offers people who play together. The project owner
chose it as the first release after daily use.

**Done when:** the group runs a full game night using whisper keys and the overlay.

Each issue says what it covers, what it leaves out and when it is done. This page holds
the order and who works where.

## Tasks

| Task | Owner | Needs | Where |
| --- | --- | --- | --- |
| [#214](https://github.com/Sinoffate/null9/issues/214) Remember verified devices between calls (0.3.0) | `network-engineer` | | Call keys |
| [#217](https://github.com/Sinoffate/null9/issues/217) Design the gaming voice screens | `ux-engineer` | | `docs/design/` |
| [#218](https://github.com/Sinoffate/null9/issues/218) Whispers in the Null9 server | `software-engineer` | | `server/` |
| [#219](https://github.com/Sinoffate/null9/issues/219) Whispers in the app: keys and sound | `network-engineer` | Messages from [#218](https://github.com/Sinoffate/null9/issues/218); [#214](https://github.com/Sinoffate/null9/issues/214) for other channels | `call-keys/`, `app/lib/call/` |
| [#220](https://github.com/Sinoffate/null9/issues/220) Choosing whisper targets, with keys | `software-engineer` | [#217](https://github.com/Sinoffate/null9/issues/217), [#219](https://github.com/Sinoffate/null9/issues/219) to finish | `app/lib/`, hotkeys |
| [#221](https://github.com/Sinoffate/null9/issues/221) Priority speaker | `software-engineer` | [#217](https://github.com/Sinoffate/null9/issues/217) for the screens | `server/`, `app/lib/call/` |
| [#222](https://github.com/Sinoffate/null9/issues/222) Overlay on Windows | `software-engineer` | [#217](https://github.com/Sinoffate/null9/issues/217) for the look | Its own package in `app/packages/` |
| [#223](https://github.com/Sinoffate/null9/issues/223) Soundboard | `software-engineer` | [#217](https://github.com/Sinoffate/null9/issues/217) for the screens | `app/lib/`, `app/lib/call/` |
| [#224](https://github.com/Sinoffate/null9/issues/224) Temporary voice channels | `software-engineer` | [#217](https://github.com/Sinoffate/null9/issues/217) for the screens | `server/`, channel list |
| [#225](https://github.com/Sinoffate/null9/issues/225) Away channel | `software-engineer` | [#217](https://github.com/Sinoffate/null9/issues/217) for the screens | `server/`, `app/lib/` |
| [#226](https://github.com/Sinoffate/null9/issues/226) Recording on a person's own device | `software-engineer` | [#217](https://github.com/Sinoffate/null9/issues/217) for the sign | `server/`, `app/lib/call/` |

Whispers follow [their security design](../whisper-keys.md).

## What can run at the same time

**First:** [#214](https://github.com/Sinoffate/null9/issues/214), [#217](https://github.com/Sinoffate/null9/issues/217), [#218](https://github.com/Sinoffate/null9/issues/218), the server parts of [#224](https://github.com/Sinoffate/null9/issues/224) and [#225](https://github.com/Sinoffate/null9/issues/225), and a
trial of the overlay ([#222](https://github.com/Sinoffate/null9/issues/222)) that shows where an ordinary window on top is enough.

**Next:** [#219](https://github.com/Sinoffate/null9/issues/219) once the whisper messages are agreed, then [#221](https://github.com/Sinoffate/null9/issues/221), [#223](https://github.com/Sinoffate/null9/issues/223) and
[#226](https://github.com/Sinoffate/null9/issues/226), which all change the call code in the app.

**Last:** [#220](https://github.com/Sinoffate/null9/issues/220), which joins the whisper parts together.

Two places need care:

- **`app/lib/call/`** is changed by [#219](https://github.com/Sinoffate/null9/issues/219), [#221](https://github.com/Sinoffate/null9/issues/221), [#223](https://github.com/Sinoffate/null9/issues/223) and [#226](https://github.com/Sinoffate/null9/issues/226). They agree
  with its owner first how a second sound gets into and out of a call, and merge one at a
  time.
- **`server/src/permissions.rs` and the database changes** are numbered. Each new
  permission or change takes the next free number when it merges, never one kept in
  advance.

## From 0.3.0 to 0.4.0

The project owner chose on 2026-12-29 to go on with 0.4.0 test versions once the features in
progress were done. So 0.3.0 has only had test versions and is never released, and its patch
notes are part of 0.4.0. Work that people can see, which waited for the 0.3.0 tag until then,
merges like any other.

Pull requests that build on each other merge in this order. The two groups can go side by
side:

1. Whispers ([#219](https://github.com/Sinoffate/null9/issues/219)), then priority speaker
   ([#221](https://github.com/Sinoffate/null9/issues/221)), the soundboard
   ([#223](https://github.com/Sinoffate/null9/issues/223)), recording
   ([#226](https://github.com/Sinoffate/null9/issues/226)) and choosing whisper targets
   ([#220](https://github.com/Sinoffate/null9/issues/220)).
2. Temporary channels ([#224](https://github.com/Sinoffate/null9/issues/224)), then the away
   channel ([#225](https://github.com/Sinoffate/null9/issues/225)).

## Out of scope

Whispers and recording on Android, an overlay on Linux, sounds stored on the server, and
recording on the server, which can't hear calls.
