# Chat, new people and hosting

Thirteen features that the project owner picked on 30 December 2026. **Nothing of it is built,** and
nothing starts before the owner has said yes to this plan. Each group then gets its issues, with an
owner and a "done when" line for each, when its turn comes. [The other plans](README.md) say where the
groups stand among everything else.

## The groups

| Group | Features | Size | Needs first |
| --- | --- | --- | --- |
| **Find your way** | [Quick switcher](#quick-switcher) | Small | Nothing |
| | [Times in everyone's own time zone](#times-in-everyones-own-time-zone) | Small | Nothing. [Events](https://github.com/Sinoffate/null9/issues/552) use the same way to show a time |
| | [Files and links of a channel](#files-and-links-of-a-channel) | Small | Nothing |
| | [Catch up](#catch-up) | Small | [Polls](https://github.com/Sinoffate/null9/issues/477) |
| **Work together** | [Turn a message into a task](#turn-a-message-into-a-task) | Medium | Nothing. Better after Catch up, which lists your tasks |
| | [Screenshot and mark up](#screenshot-and-mark-up) | Medium | Nothing |
| | [Send huge files directly](#send-huge-files-directly) | Medium | [Direct connections](https://github.com/Sinoffate/null9/pull/516), built and tried on real networks |
| **New people** | [Move in](#move-in-from-teamspeak-or-discord) | Medium | Nothing. Better after [finer permissions](finer-permissions.md), so that more of them have a match |
| | [Guest pass](#guest-pass) | Medium to large | A security design |
| **A safe home** | [Health of the host's machine](#health-of-the-hosts-machine) | Medium | [The page for the host](https://github.com/Sinoffate/null9/issues/521), which shows it |
| | [A spare server, step 1](#a-spare-server): a copy, and one button to take over | Large | A security design, and health of the host's machine |
| | [A spare server, step 2](#a-spare-server): it takes over by itself | Large | Step 1, used for a while, and a third machine |
| **Share a terminal** | [Share a terminal](#share-a-terminal) | Large | A security design and a trial |
| **iPhone** | [An iPhone app](#iphone-or-browser) | Very large | The owner's choice, a paid Apple account and a trial |

- **Find your way comes first.** It is small, and most of it can be built side by side.
- **Three groups stand alone.** Share a terminal, A safe home and iPhone can go anywhere, and wait for
  none of the others.
- **Trials can run early,** next to other work: a terminal, and a call on an iPhone.

## Rules for all of them

- The [rules for every feature](../childrens-privacy.md#rules-for-every-feature) hold. What the server
  newly keeps about a person goes into the table there, and is deleted with the account.
- Lists show only what the reader can see in its channel now, and are ordered by time or by name. Nothing guesses
  what someone would like to see.
- Private messages stay on the devices. Where a page below covers them, the app fills in that part by itself, and the server
  learns nothing.
- An older app shows something readable, or leaves the new thing out.
- `ux-engineer` draws the screens of a group before its app part is built, for desktop and Android.
- `qc-reviewer` gives out the numbers of permissions and database changes.

## Find your way

**Done when:** someone who was away for three days finds everything meant for them in a minute, without
opening each channel.

### Quick switcher

- **What it does:** Ctrl+K opens a box. A few letters find any channel, stream or person in all of
  someone's servers. Enter goes there. For a person, it opens their private messages, or their profile
  if they can't be written to.
- **With nothing typed,** it lists the places visited last, and those with something unread.
- **Joining a voice channel** always takes a second press, so that no microphone opens by accident.
- **On Android** the same box opens from the search button.
- **Only the app changes.** The names are on the device already, so nothing is sent while typing.
- **Left out:** running commands from the box, and searching messages. The search does that.

### Times in everyone's own time zone

- **What it does:** a clock button in the message box, or `/time`, picks a day and a time. Everyone reads it in
  their own time zone, with "in 3 hours" beside it. Hovering or holding shows the full date.
- **How it is sent:** as text that says the time with its zone, plus the exact moment for the app. So an
  older app still shows "30 December, 18:00 UTC". The exact form is chosen in the issue, with a test in the
  app before this one.
- **The server learns nothing new,** and nobody sees anyone's time zone.
- **Left out:** finding times by reading what people typed. "At 8" is often not a time of day.

### Files and links of a channel

- **What it does:** a page for each channel with all its files, pictures, voice messages and links, newest first. It
  filters by kind and person, finds files by name, and jumps to the message.
- **Who sees it:** those who can read the messages of that channel. Deleting the message takes its files and links out.
- **How:** the server already knows the files. For links it reads the messages of the channel, which it
  can. It opens none of them.
- **In private messages,** the app builds the same page from what is on the device.
- **Nothing new is stored,** except an index. So it is not the game shelf in the plan for more game nights, where people write
  and keep pages. A file can be linked from there.
- **Left out:** folders, and uploading without a message.

### Catch up

- **What it does:** one page for all servers with what was meant for you since you last looked: mentions, replies to
  your messages and in threads you follow, and open polls you have not answered. Each can be opened, or ticked off
  as seen. "All seen" clears the page.
- **Newest first, grouped by channel.** It never sorts by importance.
- **Muted channels** still list mentions of you, but nothing else.
- **Ticking off here** marks only that entry. The channel stays unread until it is opened.
- **Unread private messages** are a line of their own, filled in by the app.
- **What the server keeps:** which entries someone ticked off, until the message is deleted or 30 days have passed. The page goes back 30 days.
- **Later:** tasks given to you, and events you have not answered.
- **Left out:** a summary written by an AI. It would need another company, or a strong graphics card at the host.

## Work together

**Done when:** a bug found in a game goes from a marked screenshot to a task with a name on it, without leaving the channel.

### Turn a message into a task

- **What it does:** "Make a task" on any message, or typing one. Each text channel has a short list. A task has a
  title, one person or nobody, a day if wanted, and a link back to its message. Anyone who may write there can add, take, tick
  off and edit. A done task leaves the list, and can be looked up.
- **The person who gets a task** is told once, as for a mention. They can hand it back.
- **Who sees it:** those who see the channel. Nobody can be given a task in a channel that they can't see.
- **If the message is deleted,** the task stays, without the link and without any text that was copied from it. The app says so when making it.
- **Limits:** 200 open tasks for each channel. Changes by others are in the task's own history, not in the server's log.
- **Private messages** have no tasks at first.
- **Left out:** boards, sub-tasks, priorities, repeating tasks and time tracking. GitHub issues in a channel are in step 6 of the
  [roadmap](../roadmap.md).

### Screenshot and mark up

- **What it does:** a key of your choice freezes the screen. You drag over a part, add arrows, boxes, a pen, text or a cover,
  and press Send. It goes to the channel that is open in Null9, which the window names, or to another one you pick.
- **Nothing is sent without that press,** and nothing is saved on the disk unless you choose it.
- **Hiding a name really removes it.** A light blur can sometimes be read again. So it paints over the part, or makes it so
  coarse that the letters are gone, and the picture that is sent never holds what was below.
- **Any picture** can be marked up in the same way before sending. That is the whole feature on
  Android, where the system already has a screenshot key.
- **On Linux under Wayland,** no app may read the screen by itself. The
  [system's own window](https://flatpak.github.io/xdg-desktop-portal/docs/doc-org.freedesktop.portal.Screenshot.html)
  takes the picture, and Null9 opens it for marking up. How that looks depends on the desktop.
- **Games in exclusive full screen** may give a black picture. The issue tests a few, and the app says so when it happens.
- **Left out:** recording clips. The plan for more game nights has instant clips.

### Send huge files directly

- **What it does:** a file above the server's limit, 100 MB unless the host changed it, goes from one device to
  the other. The other person sees its name and size, and presses "Accept". It goes on after a break, also after a
  restart of the app.
- **It builds on [direct connections](https://github.com/Sinoffate/null9/pull/516):** the same way to connect, the same
  question before the internet address is shown, and the same rule that both have to have accepted each other. That design already sends private
  files directly up to the server's limit. New here are large sizes, reading and writing in pieces, and picking up again.
- **There is no way around through the server.** If the two networks allow no direct connection, or one person always uses the
  server, the app says so before anything starts.
- **Sealed** with a key of its own for each file, and checked piece by piece and as a whole.
- **It uses your upload.** The app shows how long it will take, has a limit for the speed, and slows down during a call.
- **A received file is never opened by itself,** and Windows is told that it came from someone else, as with a download.
- **Left out at first:** channels and groups. Sending 20 GB to nine people takes nine times the upload.

## New people

**Done when:** a TeamSpeak or Discord group stands in Null9 within ten minutes, and a friend without an account joins its call the same evening.

### Move in from TeamSpeak or Discord

- **What it does:** copies the channels, their groups, order and topics, and the roles with their permissions, into a
  new or an existing Null9 server. First a preview shows everything side by side: what is copied, what is changed to fit, and what is left out. Each
  part can be unticked. Then it all happens at once, or not at all.
- **Permissions never grow by accident.** What has no match in Null9 stays off and is listed. Administrator rights are never copied: the preview asks who gets them.
- **The person's own app does the reading,** and sends the Null9 server only the result. No password or key of the old server
  reaches the Null9 server, and none is kept.

| From | How | What the person does |
| --- | --- | --- |
| **Discord** | A [server template](https://docs.discord.com/developers/resources/guild-template), which Discord makes itself. It holds roles, channels, topics and permissions, and no people or messages | Someone who manages the server makes the template in Discord, and pastes its link |
| **TeamSpeak** | Its query interface. Servers [from 3.13 on](https://cp.nas.segfault.party/sam/server/opt/teamspeak/doc/webquery.md) have it over HTTP unless turned off, and [TeamSpeak 6](https://www.mintlify.com/teamspeak/teamspeak6-server/server-query/overview) over HTTP, HTTPS and SSH | Someone who runs the server enters its address and a key. The app warns before sending a key without encryption to another network |

- **TeamSpeak's deeper trees** have no match, because Null9 has one level of groups. The preview shows how they are flattened. Its spacers become Null9's
  spacers.
- **We don't use a Discord bot.** It would need a secret key and an app registered with Discord, and would tell us little more.
- **Not copied:** people, messages, files, bans and passwords of channels. An invite with a role is ready at the end, to post in the old place.
- **Not tried:** reading a template without a Discord sign-in, and real TeamSpeak servers. That is the first step.

### Guest pass

- **What it does:** an invite for one voice channel and one evening, up to 24 hours. The guest installs Null9, opens the
  invite, types a name and joins the call. No account, no password.
- **Others see it:** the word "guest" is next to the name everywhere, and the call says when one comes. A guest can't take a
  name that a member has.
- **What a guest can do:** hear and speak, watch shares and cameras, and write in the chat of that call if the invite says so. Not more: no list of members, no other
  channels, no older messages, no private messages, no whispers and no recording.
- **The call stays encrypted.** The guest's device joins the encryption group like any other, with a code that people can compare. The keys change when the guest leaves.
- **At the end** the app tells the guest 5 minutes before. Then the server takes them out of the call and deletes
  the guest with everything about them, except what the log keeps for 90 days for deleted accounts.
- **Staying:** a guest can make a real account at any time, if a member with that right invites them.
- **Who may** make one: a new permission, off for everyone but administrators. Each use is in the log. A host can turn it off for the whole machine.
- **The youngest age and who runs the server** are shown before joining, as for everyone.
- **It still needs the app.** Joining from a browser is [not planned](#iphone-or-browser).

## A safe home

**Done when:** the host hears about a full disk before anyone else notices, and the group is talking again within five minutes after the main machine is unplugged.

### Health of the host's machine

- **What it shows:** free disk space for files and for the database, memory, processor, network use, people and streams in calls, and the
  size and age of the newest backup. Each has a word next to it: fine, watch, act.
- **It warns the host** through Null9's own notifications, before something runs full: at 15% and at 5% free disk
  space, when memory stays short, and when the upload is close to what the host said the line can do. Each warning comes once, and says what helps.
- **Who sees it:** only accounts that can host. It is a part of the [page for the host](https://github.com/Sinoffate/null9/issues/521), which already lists health at
  a glance. That issue makes the page, and this one adds the numbers over time and the warnings.
- **What the server keeps:** numbers of the machine for 7 days, never who was in a call. Nothing leaves the machine.
- **No new rights:** the server reads what a container can read about its machine anyway. It gets no control over Docker.
- **It can't report its own death.** If the whole machine is off, no message comes. The [spare server](#a-spare-server) can send that one.
- **Left out:** temperatures, the health of disks, other containers, and messages by email.

### A spare server

The owner added a note: it should also run on other machines, and stay in step. We read that as one or more copies on
any other Linux machines, at home or elsewhere, that follow the main one all the time. One machine is in charge at any moment. Two that both accept
changes are ruled out: they would order messages and removals differently, and someone who was removed on one could still be in on the other.

#### Step 1: a copy, and one button

- **What is copied, within seconds:** the database, by PostgreSQL's own
  [streaming](https://www.postgresql.org/docs/17/warm-standby.html), shared files, and the secrets that people's sign-ins depend on.
- **The spare is a full Null9 server that waits.** It takes nobody in. It needs the same kind of processor and the same Null9 version. Updates go to the spare first.
- **Taking over:** the host presses "Take over" in the app, connected to the spare, with their password and second step, or runs one command. The apps know the
  addresses of the spares from before, and find the one in charge by themselves. Running calls end, and people join again with one press.
- **What can be lost:** the last seconds. The app says from when. A message that the sender's app still has is sent again.
- **The old machine must not come back as if nothing had happened.** Each takeover gets a higher number. A server that hears of a higher one stops serving, and so do apps. It then becomes
  the spare, after a question.
- **Works across homes** over a private encrypted connection between the machines, such as Tailscale or WireGuard. The database is never open to the internet.

#### Step 2: by itself

- **Two machines can't know** whether the other is dead or only the line between them. If both guess, both serve. PostgreSQL's own
  [guide](https://www.postgresql.org/docs/17/warm-standby-failover.html) warns that this ends in lost data.
- **So a third machine has to agree.** It is a small program without any messages or keys, and a Raspberry Pi or a cheap rented server is enough. Two of the three decide.
- **No third machine, no automatic takeover.** Then step 1's button stays, and the spare sends the host a message when the main one is silent.
- **We compare [pg_auto_failover](https://pg-auto-failover.readthedocs.io/en/main/architecture.html)** and similar tools before writing anything ourselves.

#### What needs care

- **Each spare holds everything the server holds.** Whoever has that machine can read the channels. The guide says so in its first lines. It can't hear calls or read private
  messages, like the main one.
- **[Security keys and smart cards](../security-model.md#security-keys) are bound to the server's name.** The spare keeps that name for them, whatever address it is reached at.
- **Private messages after a takeover** go on as [after a restored backup](../direct-messages.md#when-something-goes-wrong).
- **A spare in the same house** helps when a machine breaks, not when the power or the line does.

**Left out:** sharing the load between machines, and servers of different groups that talk to each other.

## Share a terminal

**Done when:** three people in a call follow a build in one person's terminal, copy an error from it, and none of them can type into it.

- **What it does:** "Share a terminal" next to "Share your screen" opens a new terminal in Null9. What it prints appears
  as real text for everyone in the voice channel. They can make it larger, scroll back and copy.
- **They can only watch.** The app has no way to send a key press to someone else's terminal, not even one that is switched off.
- **Always a new terminal.** Null9 never looks into one that is open already. Before the first
  line goes out, the app says that everything it prints can be seen, passwords and keys too.
- **"Pause" hides what comes until you go on,** and a clear mark shows while it is live. People who come later see only the current screen, not what scrolled away.
- **Encrypted like the call,** with a key that comes from the call's encryption group. The server can't read it.
- **The viewer takes text, colors and moving the cursor,** and drops everything else that a terminal can do, such as changing the clipboard, links or the window title. A
  harmful program must not reach the people who watch.
- **Sharing works on Windows and Linux.** Android can watch.
- **Building blocks:** of the known Flutter packages for this, [xterm](https://pub.dev/packages/xterm) had its last release in February 2024 and [flutter_pty](https://pub.dev/packages/flutter_pty) in January 2025, and we take
  no dependency that nobody looks after. The Rust libraries [alacritty_terminal](https://crates.io/crates/alacritty_terminal) and
  [vt100](https://crates.io/crates/vt100) had releases in 2026. For starting the shell, [portable-pty](https://crates.io/crates/portable-pty) is from
  February 2025, so `security-engineer` checks that one first.
- **First a trial:** a program that prints very fast must not disturb the voice.
- **Left out:** letting others type, keeping a recording, and sharing in text channels.

## iPhone or browser

**Done when:** someone with an iPhone holds a one-hour call with the group, half of it with the phone locked.

We recommend an iPhone app, and no browser version.

| | iPhone app | Browser version |
| --- | --- | --- |
| Reaches | iPhones and iPads | Every device |
| Can the server be kept from hearing the call? | Yes, as today | **No.** The server hands out the page each time, so a dishonest server could hand out one that listens. That breaks the first promise of Null9 |
| Talking with the phone locked | [Yes](https://github.com/livekit/client-sdk-flutter) | Not reliably |
| How much of the app is reused | Most of the screens. Microphone, keys, files and notifications need parts for iOS | Few of the parts below the screens: the key library, noise removal and storage of keys all need another way |
| Cost | [99 US dollars a year](https://developer.apple.com/help/account/membership/program-enrollment/) to Apple | None |

Browsers do have [what sealing a call takes](https://caniuse.com/mdn-api_rtcrtpscripttransform). The page itself is the problem.

What an iPhone app means:

- **Someone has to pay Apple and be named.** For a single person, Apple shows the legal name as the seller. Nobody who uses Null9 pays, but this is a yearly cost.
- **How friends get it:** [TestFlight](https://developer.apple.com/help/app-store-connect/test-a-beta-version/testflight-overview/), Apple's way for test versions, takes up to 10,000 people. Apple may review the
  first version, and each one stops working after 90 days. The App Store has no such end, and a full review.
- **Updates come through Apple,** so our own [updater](../decisions/0006-signed-updates.md) isn't used there.
- **Messages while the app is closed** must go through Apple, with a key that belongs to whoever publishes the app. That key can lie on the group's own server. Other hosts would
  need a service that we run, which Null9 has ruled out. So the first version rings and notifies only while it is open or in a call.
- **We need a real iPhone to test.** GitHub's machines can build it without one.
- **First version:** sign in, channels, messages, voice, and watching shares. Later: cameras, sharing the screen, notifications.
- **First a trial of a few days:** an encrypted call with the phone locked, on a real iPhone. Before the paid account it also needs a Mac to put the app on that phone.

## What needs an answer first

From the project owner:

1. Is an iPhone app worth 99 US dollars a year, or does this wait?
2. For the spare server: is there a second machine, and does it stand in the same house?

From `security-engineer`, before the group in question is built: share a terminal, guest pass and the spare server each need a design of their own, with a
[decision record](../decisions/README.md) for the spare server and for guests.

**Nothing was tried yet.** What this page says about Discord, TeamSpeak, Apple and PostgreSQL comes from the pages linked here.
