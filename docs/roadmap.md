# Roadmap

Voice comes before features because it is the riskiest part and everything else
depends on it. Work from a later step may start early when it does not depend on
the voice results. A step is finished only when its "done when" line is met.

## 1. Set up the project (done)

Repo, automated checks, documentation and agent roles.

**Done when:** a small test change goes from planner to engineer to reviewer to
merge.

## 2. Prove the voice and screen sharing (current)

A bare client and one server that hold an encrypted call between Windows, Linux
and Android, with screen sharing from desktop.

- Test Linux screen sharing first, because it could change the app framework.
- Agree on targets for delay, audio quality and server load before building.
- Test Opus 1.6 features only after plain Opus works. Done:
  [they did not help](voice-settings.md#the-version-of-opus).
- Follow the [step 2 plan](plans/step-2-voice-proof.md) for targets and tasks.

**Done when:** the group holds a one-hour call and the measurements meet the
agreed targets.

## 3. Build the version nullHybrid uses daily

Accounts, servers, channels, roles, text chat with threads and search, file
sharing, and the real interface. The service behind accounts, channels and chat
starts alongside step 2.

- **Permissions:** settings for channel groups and single people, timeouts, voice
  moderation and a log ([#44](https://github.com/Sinoffate/null9/issues/44)).
- **Screen sharing:** recommended settings when someone starts a share
  ([#29](https://github.com/Sinoffate/null9/issues/29)), watching a share without
  joining the voice channel ([#269](https://github.com/Sinoffate/null9/issues/269)),
  streaming from OBS ([#310](https://github.com/Sinoffate/null9/issues/310)),
  [streams](streams.md) without joining voice, with a chat
  ([#322](https://github.com/Sinoffate/null9/issues/322)), and shares of HDR screens that
  look right ([#303](https://github.com/Sinoffate/null9/issues/303)).
- **Voice:** shorter gaps when a network loses packets in bursts
  ([#72](https://github.com/Sinoffate/null9/issues/72)).
- **Hosting:** an optional way to reach the server over Tailscale, with no router ports
  open ([#69](https://github.com/Sinoffate/null9/issues/69)).
- **Trust:** verifying a person once instead of in every call
  ([#214](https://github.com/Sinoffate/null9/issues/214)).
- **Linux:** sharing single windows under Wayland
  ([#216](https://github.com/Sinoffate/null9/issues/216)).
- **Talking:** saying when the system blocks the microphone
  ([#215](https://github.com/Sinoffate/null9/issues/215)), microphone setup ([#73](https://github.com/Sinoffate/null9/issues/73)),
  push to talk while a game is in front
  ([#74](https://github.com/Sinoffate/null9/issues/74)) and less background noise
  ([#75](https://github.com/Sinoffate/null9/issues/75)).
- **Notifications:** on desktop ([#76](https://github.com/Sinoffate/null9/issues/76)) and on
  Android without requiring Google ([#77](https://github.com/Sinoffate/null9/issues/77)).
- **Chat:** reactions ([#78](https://github.com/Sinoffate/null9/issues/78)), formatted text
  ([#79](https://github.com/Sinoffate/null9/issues/79)) and images
  ([#80](https://github.com/Sinoffate/null9/issues/80)).
- **App screens:** settings, the theme maker, making channels, search and followed
  threads ([#92](https://github.com/Sinoffate/null9/issues/92)).
- **Profiles:** a picture that can move, and a few words about yourself
  ([#312](https://github.com/Sinoffate/null9/issues/312)).
- **Games:** which game someone plays, with what the game says about it, if they turn that on
  ([#373](https://github.com/Sinoffate/null9/issues/373)).
- **Updates:** patch notes in the app, asking whether to check for new versions
  ([#100](https://github.com/Sinoffate/null9/issues/100)), signed releases
  ([#102](https://github.com/Sinoffate/null9/issues/102)) and installing updates from the app
  ([#103](https://github.com/Sinoffate/null9/issues/103)).
- **Signing in:** an optional second step, with a code from any authenticator app
  ([#377](https://github.com/Sinoffate/null9/issues/377)), or a security key or smart card
  ([#405](https://github.com/Sinoffate/null9/issues/405)).
- **Privacy:** deleting an account ([#168](https://github.com/Sinoffate/null9/issues/168)), and
  showing who runs a server and its youngest age before someone joins
  ([#169](https://github.com/Sinoffate/null9/issues/169)). [Children's privacy](childrens-privacy.md)
  says why.

**Done when:** the group uses it as its main voice app for two weeks.

## 4. Match TeamSpeak for gaming voice

The [plan](plans/step-4-gaming-voice.md) says who builds what, and in which order.

- Whisper keys, following [their security design](whisper-keys.md)
  ([#218](https://github.com/Sinoffate/null9/issues/218), [#219](https://github.com/Sinoffate/null9/issues/219),
  [#220](https://github.com/Sinoffate/null9/issues/220))
- Priority speaker, which makes others quieter while a leader talks
  ([#221](https://github.com/Sinoffate/null9/issues/221))
- An overlay that shows who is talking, on Windows first
  ([#222](https://github.com/Sinoffate/null9/issues/222))
- A soundboard ([#223](https://github.com/Sinoffate/null9/issues/223))
- Temporary voice channels ([#224](https://github.com/Sinoffate/null9/issues/224)), and moving
  idle people to an away channel ([#225](https://github.com/Sinoffate/null9/issues/225))
- Recording a call on a person's own device, with a sign that everyone in the call sees
  ([#226](https://github.com/Sinoffate/null9/issues/226)). A changed app could hide that sign,
  and the app says so.
- Permissions as fine as TeamSpeak's, with [a plan of their own](plans/finer-permissions.md).
  They don't hold up the release.

**Done when:** the group runs a full game night using whisper keys and the overlay.

## 5. Match Discord between friends

The [plan](plans/step-5-social.md) says who builds what, and in which order.

- Direct messages and small groups, with calls. Decided by the project owner,
  2026-12-26: only the people in them can read them. That covers files and voice messages
  sent there too, so search runs on each device. [Direct messages](direct-messages.md) has the
  design ([#481](https://github.com/Sinoffate/null9/issues/481) to
  [#484](https://github.com/Sinoffate/null9/issues/484) build it, then
  [#494](https://github.com/Sinoffate/null9/issues/494) and
  [#496](https://github.com/Sinoffate/null9/issues/496) for the history on a new device)
- Calls, messages and files between two people go [directly](direct-connections.md) from device to
  device. Decided by the project owner, 2026-12-30. The server holds a sealed message only while
  someone is away, and carries a call only when no direct connection works
  ([#691](https://github.com/Sinoffate/null9/issues/691),
  [#692](https://github.com/Sinoffate/null9/issues/692))
- Cameras in calls ([#473](https://github.com/Sinoffate/null9/issues/473)), and sharing a
  screen from Android ([#474](https://github.com/Sinoffate/null9/issues/474))
- [Watching videos](watch-together.md) from YouTube and Plex together, in step
  ([#529](https://github.com/Sinoffate/null9/issues/529)). The release does not wait for it
- A status people write themselves ([#475](https://github.com/Sinoffate/null9/issues/475))
- Pinned messages ([#476](https://github.com/Sinoffate/null9/issues/476)), voice messages
  ([#479](https://github.com/Sinoffate/null9/issues/479)), custom emoji
  ([#478](https://github.com/Sinoffate/null9/issues/478)) and polls
  ([#477](https://github.com/Sinoffate/null9/issues/477))
- Link previews ([#480](https://github.com/Sinoffate/null9/issues/480)).
  `security-engineer` first picks a way to fetch them that exposes neither the reader's
  address nor the server's private network
  ([#471](https://github.com/Sinoffate/null9/issues/471))
- [Finding a game](games-in-common.md) that everyone in a group has
  ([#539](https://github.com/Sinoffate/null9/issues/539)). The release does not wait for it
- [Asking for films and series](media-requests.md) for the group's Plex server through Seerr
  ([#542](https://github.com/Sinoffate/null9/issues/542)). The release does not wait for it

**Done when:** the group no longer opens another app to message or see each other.

### Game nights, after 0.5.0

Five small releases, 0.5.1 to 0.5.5, with 19 features that the project owner picked on
2026-12-30, before step 6. The [plan](plans/game-nights.md) has them: planning game nights, the group's own game
servers, shared memories, a whiteboard and tabletop, and sound.

## 6. Match Slack for development work

- Incoming webhooks, and bots with their own limited sign-in
- GitHub pull requests, issues and build results in a channel
- Forum channels with tags
- Drafts, scheduled messages, saved messages and reminders
- Drawing on a shared screen
- Shared notes for each channel

**Done when:** Null9's own development is followed from inside Null9 for two weeks.

## 7. Prepare for the public

Simple server installer, server updates, backups, load tests and an outside security
review. Check the Null9 name for trademarks, domains and app stores.

- Moderation and admin tools, with [a plan of their own](plans/moderation.md). Reports, slow
  mode and other fast tools are being built early, next to step 5. Automatic rules, checks for
  new members and a page for the host come last
- Giving a person a copy of their data ([#170](https://github.com/Sinoffate/null9/issues/170)), and
  a limit on how long messages are kept ([#172](https://github.com/Sinoffate/null9/issues/172))
- Legal advice on children's privacy and app laws, before strangers can install Null9
- Staying signed in to several Null9 addresses at once
  ([#93](https://github.com/Sinoffate/null9/issues/93))
- The app in more languages

**Done when:** someone outside the group sets up a server using only the
documentation.
