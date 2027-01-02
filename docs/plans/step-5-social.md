# Step 5: messages and cameras between friends

Release 0.5.0 matches what friends use in Discord. The project owner asked on 2026-12-30 to
start building it while 0.4.0 is being tested.

**Done when:** the group no longer opens another app to message or see each other.

Each issue says what it covers, what it leaves out and when it is done. This page holds
the order and who works where. Profiles, reactions, typing signs, mentions and showing which
game someone plays are built already.

## Tasks

| Task | Owner | Needs | Where |
| --- | --- | --- | --- |
| [#470](https://github.com/Sinoffate/null9/issues/470) Design private direct messages | `security-engineer` | | `docs/` |
| [#471](https://github.com/Sinoffate/null9/issues/471) Choose how to fetch link previews | `security-engineer` | | `docs/decisions/` |
| [#472](https://github.com/Sinoffate/null9/issues/472) Design the screens | `ux-engineer` | | `docs/design/` |
| [#473](https://github.com/Sinoffate/null9/issues/473) Cameras in calls | `network-engineer` | [#472](https://github.com/Sinoffate/null9/issues/472) for the look, and which key to use | `server/`, `call-keys/`, `app/lib/call/` |
| [#474](https://github.com/Sinoffate/null9/issues/474) Sharing a screen from Android | `network-engineer` | | `app/android/`, `app/lib/call/` |
| [#475](https://github.com/Sinoffate/null9/issues/475) A status | `software-engineer` | [#472](https://github.com/Sinoffate/null9/issues/472) for the look | `server/src/presence.rs`, people list, notifications |
| [#476](https://github.com/Sinoffate/null9/issues/476) Pinned messages | `software-engineer` | | `server/src/messages.rs`, chat |
| [#477](https://github.com/Sinoffate/null9/issues/477) Polls | `software-engineer` | [#476](https://github.com/Sinoffate/null9/issues/476) | The same |
| [#478](https://github.com/Sinoffate/null9/issues/478) Your own emoji | `software-engineer` | | `server/`, `app/lib/reactions/`, `app/lib/message_body/` |
| GIFs that a server keeps for everyone to send | `software-engineer` | [#478](https://github.com/Sinoffate/null9/issues/478) | `server/src/gifs.rs`, `app/lib/gifs/` |
| [#479](https://github.com/Sinoffate/null9/issues/479) Voice messages in channels | `software-engineer` | | `app/lib/files/`, `app/lib/voice_input/` |
| [#480](https://github.com/Sinoffate/null9/issues/480) Link previews | `software-engineer` | [#471](https://github.com/Sinoffate/null9/issues/471) | Chat, and `server/` if the choice needs it |
| [#529](https://github.com/Sinoffate/null9/issues/529) [Watching videos together](../watch-together.md) | `software-engineer` | Its design. In `app/lib/call/`, [#484](https://github.com/Sinoffate/null9/issues/484) goes first | `server/`, `app/lib/` |
| [#481](https://github.com/Sinoffate/null9/issues/481) Direct messages in the Null9 server | `software-engineer` | [#470](https://github.com/Sinoffate/null9/issues/470) | `server/` |
| [#482](https://github.com/Sinoffate/null9/issues/482) Direct messages in the app: keys, history and search | `network-engineer` | [#470](https://github.com/Sinoffate/null9/issues/470) | `call-keys/`, `app/` |
| [#483](https://github.com/Sinoffate/null9/issues/483) Direct messages in the app: screens and notifications | `software-engineer` | [#472](https://github.com/Sinoffate/null9/issues/472), [#482](https://github.com/Sinoffate/null9/issues/482) to finish | `app/lib/` |
| [#494](https://github.com/Sinoffate/null9/issues/494) Copying private messages to a new device | `network-engineer` | [#482](https://github.com/Sinoffate/null9/issues/482) | The same as [#482](https://github.com/Sinoffate/null9/issues/482) |
| [#496](https://github.com/Sinoffate/null9/issues/496) A locked backup of private messages | `software-engineer`, `network-engineer` | [#481](https://github.com/Sinoffate/null9/issues/481), [#482](https://github.com/Sinoffate/null9/issues/482) | `server/`, `app/` |
| [#998](https://github.com/Sinoffate/null9/issues/998) Files come along to a new device | `network-engineer` | [#494](https://github.com/Sinoffate/null9/issues/494), and files on the device from [#692](https://github.com/Sinoffate/null9/issues/692) | `call-keys/`, `app/` |
| [#691](https://github.com/Sinoffate/null9/issues/691) [Direct connections](../direct-connections.md) in the Null9 server | `software-engineer` | [#481](https://github.com/Sinoffate/null9/issues/481) | `server/` |
| [#692](https://github.com/Sinoffate/null9/issues/692) Private messages and files directly between two devices | `network-engineer` | Nothing for the connection itself; [#482](https://github.com/Sinoffate/null9/issues/482), [#483](https://github.com/Sinoffate/null9/issues/483) and [#691](https://github.com/Sinoffate/null9/issues/691) for messages | `app/lib/` |
| [#484](https://github.com/Sinoffate/null9/issues/484) Calls from a direct message, directly between two people | `network-engineer` | [#481](https://github.com/Sinoffate/null9/issues/481), [#483](https://github.com/Sinoffate/null9/issues/483), [#691](https://github.com/Sinoffate/null9/issues/691), the connection from [#692](https://github.com/Sinoffate/null9/issues/692); [#473](https://github.com/Sinoffate/null9/issues/473) for pictures | `server/`, `app/lib/call/` |
| [#511](https://github.com/Sinoffate/null9/issues/511) A friends list | `software-engineer` | [#475](https://github.com/Sinoffate/null9/issues/475) and [#483](https://github.com/Sinoffate/null9/issues/483) for the screens | `server/src/friends.rs`, `app/lib/friends/` |
| [#539](https://github.com/Sinoffate/null9/issues/539) [Finding a game to play together](../games-in-common.md) | `software-engineer` | Its design. The release does not wait for it | `server/`, `app/lib/activity/` |
| [#542](https://github.com/Sinoffate/null9/issues/542) [Asking for films and series](../media-requests.md) | `software-engineer` | Its design. Shares the Plex sign-in with [#529](https://github.com/Sinoffate/null9/issues/529) | `server/src/servers.rs`, `app/lib/` |

## What can run at the same time

**First:** the three designs, and [#473](https://github.com/Sinoffate/null9/issues/473), [#474](https://github.com/Sinoffate/null9/issues/474), [#475](https://github.com/Sinoffate/null9/issues/475), [#476](https://github.com/Sinoffate/null9/issues/476), [#478](https://github.com/Sinoffate/null9/issues/478) and [#479](https://github.com/Sinoffate/null9/issues/479). Where the look is not
designed yet, the server and the parts without screens come first.

**Next:** [#477](https://github.com/Sinoffate/null9/issues/477) after pinned messages, and [#480](https://github.com/Sinoffate/null9/issues/480) after the choice of how to fetch.

**Direct messages** merge only after their design ([#493](https://github.com/Sinoffate/null9/pull/493)): [#481](https://github.com/Sinoffate/null9/issues/481) and [#482](https://github.com/Sinoffate/null9/issues/482) side by side, then [#483](https://github.com/Sinoffate/null9/issues/483), then [#484](https://github.com/Sinoffate/null9/issues/484).
[#494](https://github.com/Sinoffate/null9/issues/494) and [#496](https://github.com/Sinoffate/null9/issues/496) follow [#482](https://github.com/Sinoffate/null9/issues/482), and nothing waits for them.

**Direct connections** between two people come on top: [#691](https://github.com/Sinoffate/null9/issues/691) after [#481](https://github.com/Sinoffate/null9/issues/481). [#692](https://github.com/Sinoffate/null9/issues/692) starts with the connection between two
devices, which needs nothing else. Messages go through the server until it is done. [#484](https://github.com/Sinoffate/null9/issues/484) uses the same connection.

Three places need care:

- **`app/lib/call/`** is changed by cameras, by sharing from Android and by [#484](https://github.com/Sinoffate/null9/issues/484). They merge one at a
  time, in that order.
- **The chat and `server/src/messages.rs`** are changed by [#476](https://github.com/Sinoffate/null9/issues/476) to [#480](https://github.com/Sinoffate/null9/issues/480). The same holds there.
- **Permissions and database changes** are numbered. `qc-reviewer` gives out each number, so ask
  before adding one. A number that is never used leaves a gap, which does no harm.

## Keeping it out of 0.4.0

0.4.0 is not released yet, and pull requests that wait for a release grow hard to merge. So
work for 0.5 merges like any other, under these rules:

- **In the app,** everything a person could notice is behind one switch, "Try what is coming
  in 0.5.0". Only test versions have it, and it starts off. A test checks that a stable version
  can't turn it on. [#475](https://github.com/Sinoffate/null9/issues/475) brings the switch.
- **The server has no such switch.** Each server part has to be complete and safe on its own,
  and apps of 0.4 have to keep working with it.
- **The switch hides things and is no protection.** What is behind it gets the full review.
  What 0.4 has already is tested with the switch off and on.
- **When someone else uses something new,** an app of 0.4, or one with the switch off, shows
  something readable or leaves it out. It never shows something wrong: a camera is not taken
  for a shared screen, and a poll or a voice message appears as a plain message. Each pull
  request has a test for that.
- **Patch notes** for this step go in [a file of their own](step-5-patch-notes.md), not in
  `app/CHANGELOG.md`, because the app shows everything in there.
- Once 0.4.0 is tagged, one pull request removes the switch and moves the patch notes to
  `app/CHANGELOG.md`.

What comes after 0.5.0 is being built already, and must not hold up 0.5.0. It follows the same
rules with a switch of its own, "Try what comes after 0.5.0", which is `triesLater` in the
settings. Each switch works whether the other is on or off. Its patch notes go in
[another file](later-patch-notes.md), and the switch goes away once 0.5.0 is out.

## Out of scope

GIF search, which would send searches to another company, stickers, blurred backgrounds, and
appearing offline while connected.
