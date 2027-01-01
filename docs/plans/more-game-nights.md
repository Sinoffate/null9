# More for game nights, and making it yours

Eleven features that the project owner picked on 30 December 2026. The owner agreed to this
plan the same day. **Nothing of it is built.** Each feature gets its issues when its turn comes. It builds on the
[plan for game nights](https://github.com/Sinoffate/null9/pull/549), called "the first plan" here.

## Where each one goes

Most of them fit into a release of the first plan. [The order after 0.5.0](order-after-0.5.0.md)
puts them next to everything else that the owner picked that day.

| Feature | Size | Goes with | Needs first |
| --- | --- | --- | --- |
| [Ready check](#ready-check) | Small | 0.5.1 Game night | [Rounds](#one-shared-part-rounds) |
| [Spin the wheel](#spin-the-wheel) | Small | 0.5.1 Game night | Rounds |
| [Game shelf](#game-shelf) | Medium | 0.5.2 Home server | Roles, which exist |
| [Channel pet](#channel-pet) | Medium | 0.5.3 Memories | Drawings by `ux-engineer` |
| [Small games](#small-games) | Medium | 0.5.4 The table | Rounds. One of them also needs the whiteboard |
| [Secret roles](#secret-roles) | Medium | 0.5.4 The table | Rounds, and muting by the server |
| [Sound packs](#sound-packs) | Small | Make it yours | Nothing new |
| [Settings for each game](#settings-for-each-game) | Medium | Make it yours | Nothing new. The overlay part waits for the overlay |
| [Rearrange the app](#rearrange-the-app) | Large | Make it yours | Nothing new |
| [Instant clips](#instant-clips) | Large | Livelier streams | A trial, a new build of the media library, and a way to play video safely |
| [Pass the controller](#pass-the-controller) | Large | Phone and couch | A security design, and a trial |

## Rules for all of them

The [rules of the first plan](https://github.com/Sinoffate/null9/pull/549) hold here too. Also:

- **Nothing here can open a microphone,** or make anyone louder to others.
- **Nothing is counted about a single person,** and nobody loses anything by staying away.
- **Game rules run on the server,** so a changed app can't cheat. Whoever runs the server could
  look at hidden things, and the app says so where it matters.

## One shared part: rounds

Ready checks, the wheel, secret roles and small games are all something short that people in one
channel do together. So the server gets one part for them, a **round**: who started it, who takes
part, whose turn it is, and what each person may see.

- It lives in the server's memory and ends with the call, or after 10 minutes without a move.
  Nothing is stored, and a restart ends it.
- Each person gets only what they may see. Hidden things are never sent to the others' apps.
- One round at a time in a channel. Who started it, or someone with `move_members`, can end it.
- An app that knows rounds, but not this kind, shows a line of text that comes with it. Apps from before
  0.5.1 show nothing, so a ready check counts those people as missing.

The session timer and the team splitter of the first plan stay as they are, because they must
survive a restart.

## Goes with 0.5.1 Game night

| Task | Owner | Needs |
| --- | --- | --- |
| [#565](https://github.com/Sinoffate/null9/issues/565) Design the ready check and the wheel | `ux-engineer` | |
| [#566](https://github.com/Sinoffate/null9/issues/566) Ready check, with the shared part for rounds | `software-engineer` | [#565](https://github.com/Sinoffate/null9/issues/565) |
| [#567](https://github.com/Sinoffate/null9/issues/567) Spin the wheel | `software-engineer` | [#565](https://github.com/Sinoffate/null9/issues/565), [#566](https://github.com/Sinoffate/null9/issues/566) |

### Ready check

- **What it does:** someone in a voice channel presses "Ready check". Everyone there sees one
  button, and who has pressed it. When the last one is ready, a sound plays for all.
- **It ends** by itself after 2 minutes and then says who was missing. People who come later are
  asked too. Those who leave don't hold it up. With fewer than two people left, it stops without a result.
- **A hotkey** can answer it, so that nobody has to leave their game.
- **Each person can turn the sound off.** It never plays into the call.
- **Left out:** repeated asking, and marking people as away.

### Spin the wheel

- **What it does:** someone puts in 2 to 30 entries, or fills it with the people in the channel or
  the games of a vote. Everyone sees the same wheel land on the same entry.
- **The server picks the entry** before the wheel turns. The turning is only for show, and people who
  want less motion see the result at once.
- **"Take it out and spin again"** is there for making an order.
- **Left out:** entries that count more than others, and saved wheels.

## Goes with 0.5.2 Home server

### Game shelf

The owner asked for a knowledge base for each group, where people need the right role to see a
server's information. We read "group" as one Null9 server.

- **What it does:** a "Games" page with an entry for each game the group plays. An entry has
  sections, such as how to join, mods, maps and rules, with text, pictures and files.
- **Who sees it:** each entry and each section can be limited to roles. A new section with an
  address or a password starts closed to everyone but those who manage the shelf, until they pick
  roles.
- **A closed section** shows neither its title nor that it exists. The server never sends it to
  the app of someone without the role. No number, gap, search or notification gives it away.
- **Who may edit:** a new permission. Whoever has it can read every section, so that none ends up with
  nobody who can repair it. The app says so where the permission is given.
- **Earlier versions are kept for 30 days,** so that a mistake can be taken back. So are sections and games
  that were taken off. Someone who may not see a section can't see its earlier versions.
- **The panel of game servers from the first plan** follows the shelf, because it would otherwise
  give away the address. For someone who may not see a linked section:
  - The Null9 server leaves that game server out. Their app gets no name, address, map or player count,
    and nothing says that something is hidden.
  - The permission to restart game servers does not open it. A restart needs both, and the server
    checks both each time.
  - The server's log says only "a game server" to them.
- **A game server without a section** shows to every member. The host is told so when adding one.
- **Whoever runs the Null9 server can read all of it,** also passwords of game servers. The app says
  so where people type one, and [streamer mode](../security-model.md#streamer-mode) hides them. They
  are never logged.
- **Links to other parts:** [games in common](https://github.com/Sinoffate/null9/pull/541) can lead to
  an entry, and an entry can start "Ask for players".
- **Built to be used again:** step 6 of the [roadmap](../roadmap.md) has shared notes for each
  channel. They can use the same pages.
- **Left out:** writing on one page at the same time, installing mods, and fetching anything from
  the web.

## Goes with 0.5.3 Memories

### Channel pet

- **What it does:** a small creature lives in a voice channel. It looks up when someone arrives,
  sleeps when the channel is empty, and grows with every game night. The group names it.
- **A game night** is a call with at least 3 people for at least 30 minutes, once a day.
- **The server keeps** its name, its kind, and how many game nights it had. It does not keep who was
  there.
- **It never gets hungry, ill or sad,** and never asks anyone to come back. That would be a trick to
  make people open the app.
- **Off until someone who can change the channel adds it.** Each person can hide it. It rests while
  Null9 is not in front, so it costs a game nothing.
- **Left out:** pets of single people, trading, and anything to collect.

## Goes with 0.5.4 The table

### Small games

- **First three:** four in a row for two, a quiz with questions that people write themselves, and
  draw and guess. The last one uses the whiteboard.
- **Others in the channel can watch.** Someone who leaves loses their place after a minute, and in four
  in a row someone else can take it.
- **Each game is a part of Null9.** Games from others would mean running strangers' code.
- **Questions** come from the group, so we need no list with a licence.
- **Left out:** scores over time, playing for anything, and playing against the computer.

### Secret roles

- **What it does:** the person who leads the game picks roles and how many of each. The server deals
  them. Each person sees only their own, and those who should know each other, such as the
  werewolves, see that too.
- **At night, the server mutes everyone who joined the game.** It takes away the right to send
  sound, as when a moderator mutes someone. So it does not depend on each app.
- **It mutes everyone in the game alike,** never by role. Otherwise the mute would give away who is what.
  Each person sees that the game muted them.
- **Everyone agrees first.** People press "Join the game" and are told that it can mute them. Leaving
  the game ends that at once. Those who did not join are never muted by it.
- **Anyone can unmute at any moment,** also during a night. The app asks "Unmute and leave the game?", and
  one press does both. The server always accepts it, and only a moderator's mute stays.
- **It cuts off all their sound,** also the soundboard, whispers and the sound of a shared screen.
- **Whoever leads doesn't play,** isn't muted, and sees every role and what was picked, because Null9
  doesn't know the rules of the games. People are told so before they join.
- **When the night ends,** nobody's microphone opens by itself. Everyone who was muted stays muted until
  they unmute themselves. A mute by a moderator stays too.
- **If the leader's app is gone for 30 seconds,** or the night lasts longer than 5 minutes, it ends.
- **By day, the game waits for the talk.** The 10 minutes of a [round](#one-shared-part-rounds) don't count
  while whoever leads is in the call. The game ends when they end it, or a minute after they are gone.
- **The night's choices** are made by pressing a name, so nobody has to speak.
- **Left out:** the rules of particular games, and secret voice talks at night. Whispers can follow
  later.

## Make it yours

### Sound packs

- **What it does:** a full set of the app's own sounds, such as mute, join and leave, in one file.
  People share it in a chat or on the server, and switch with one press. "Undo" goes back.
- **Built like [shared themes](../security-model.md#shared-themes):** a file with a few named parts,
  bare samples of at most 3 seconds each, and nothing to decode. The server and the app refuse
  anything else.
- **Never in a pack:** the sound that says someone records, the one for a whisper, and the personal
  join sounds. No pack can make muting silent. A sound that is too loud is made quieter.
- **The app says** that people may only share sounds that they may pass on.
- **Left out:** packs for the soundboard.

### Settings for each game

- **What it does:** someone picks a game and chooses the talk key, how the microphone opens, the
  volumes of people and of sounds, and later the overlay. Null9 switches when the game starts, and
  back when it ends.
- **It has its own switch, off at first.** It finds games in the same way as
  [which game someone plays](../security-model.md#which-game-someone-plays), looks only for those
  that have settings, and tells nobody. Using one does not turn on the other. The security model
  has to say this, because it now promises to look at no programs while that is off.
- **Switching never opens the microphone.** If the new way of talking would open it, the person stays
  muted and is told. While they hold a talk key, the change waits.
- **Kept on the device,** as with the other settings for keys and microphones.
- **On Wayland,** the desktop asks again when keys change. So there, only volumes switch by
  themselves at first.
- **On phones** it is left out, because Null9 can't see which game runs.
- **The overlay** is only a [trial](../../tests/overlay/README.md) so far.

### Rearrange the app

- **What it does:** in the normal view, people drag the channel list, people, chat, streams and call
  controls to where they want them, change their size, and hide some. "Back to normal" is always
  there.
- **Shared like a theme,** as a file with a fixed list of panels and places. It holds nothing that
  could run or load anything, and the app refuses names it does not know.
- **What no layout can hide or cover:** mute, deafen, leave, the sign for encryption, warnings, and
  signs that someone records or that viewers hear the microphone. If the window gets too small, the
  normal layout takes over.
- **Keyboard and screen readers** follow the new order, and panels can be moved without dragging.
- **First step:** the normal view is split into panels with nothing changed to see. That is most of
  the risk, and `tech-debt-engineer` looks at it before the editor is built.
- **On Android,** the first version only changes the order of pages.
- **Left out:** layouts for the [other interfaces](../design/main-screens.md#other-interfaces), and
  new panels made by others.

## Clips

### Instant clips

- **What it does:** a key saves the last 30 seconds of a stream that someone watches or sends. They
  see it, cut the ends, and post it or keep it.
- **Off until someone turns it on,** for each stream anew. While it is on, a sign shows it. The last
  30 seconds are kept in memory only, and are gone when the stream closes.
- **What is in it:** the picture and the sound of the stream. **No voices from the call,** because
  that would be a recording, which has [rules and a sign of its own](../call-keys.md#recording-a-call).
- **The person who streams** sees who has clips turned on. One switch turns off both clips and going
  back for everyone who watches. A pause card empties the buffer, so what was covered stays covered.
  As with recording, a changed app can ignore that, and the app says so.
- **A posted clip is a file in the channel.** The stream was hidden from the server, and the clip is
  not. The app says so before the first one is posted.
- **How:** the app keeps the encoded pictures that it gets anyway, and puts them into a file, so
  nothing is encoded twice. Three things stand in the way:
  - A clip can only start at a full picture. Null9's own streams send those only when a viewer needs
    one, so the app has to ask for one every few seconds. That costs some upload.
  - Our media library does not hand over pictures that are decrypted but still encoded. It needs a
    small patch and [a build of our own](../decisions/0011-own-build-of-the-media-library.md), which
    `security-engineer` reviews. Android uses the ready-made library, so desktop comes first.
  - Memory: 30 seconds take about 30 MB at 8 Mbps, and 105 MB at 28 Mbps. There is a limit, and a
    heavy stream gets a shorter clip. The buffer is never written to the disk.
  - A viewer with a slow connection may later get [a smaller picture](https://github.com/Sinoffate/null9/pull/561)
    in the middle of a stream. The buffer has to cope with that.
- **One buffer for two features:** rewinding a stream, from the
  [plan for calls and streams](https://github.com/Sinoffate/null9/pull/561), uses the same one.
- **Playing clips is a large part too.** The app plays no video files today, and a file from a stranger
  can attack the program that opens it. It must play only the narrow kind of file that Null9
  writes, after a strict check, and only in the [program without keys](../decisions/0011-own-build-of-the-media-library.md) that
  decodes streams. Until that exists, a clip is a file to download.
- **Your own screen without streaming** comes second. It means recording the screen all the time,
  which costs a game some speed and can catch private things.
- **Left out:** clips longer than 30 seconds, and editing.

## On its own

### Pass the controller

A friend watches a stream, and their gamepad works in the game of the person who streams.

`security-engineer` [agrees](https://github.com/Sinoffate/null9/pull/562) with this shape:

- **A gamepad and nothing else:** a fixed set of buttons, sticks and triggers. Never a keyboard, a
  mouse or text, because those could do anything on the computer.
- **The person who streams picks one viewer** from the [viewers list](../watch-keys.md). It is off at
  the start of every stream, a sign shows it all the time, one press or a hotkey ends it, and it
  ends with the stream.
- **Nobody else can press buttons.** What the friend presses goes through the Null9 server, sealed
  and signed between just those two devices with the same library as calls. So neither the server
  nor another viewer can make up a press.
- **A small program without keys** makes the gamepad for the game. It takes only messages of one
  fixed size and form, checks every value in them, and limits how many it takes in a second. If
  nothing arrives for a moment, it lets go of all buttons.
- **Only while the game is in front.** The person who streams chooses the game's window. The app passes
  presses on only while it is sure that this window is in front, and pauses in every other case, also when it
  can't tell. KDE and Steam can turn any gamepad into a mouse and keyboard while no game uses it, and
  the app warns about that.
- **It pauses by itself** when the screen locks or nobody presses anything for a while.
- **If the two never compared codes,** the app says so clearly at the moment of handing over, and
  asks. It does not forbid it.

**Linux comes first. There is no Windows version for now,** because `security-engineer` accepts none
of the ready-made drivers there. It needs one that is maintained, has a clean licence, is signed
through Microsoft, and contacts nobody. A game only sees a gamepad that a driver makes. What we
found on 30 December 2026:

| Way | Problem |
| --- | --- |
| [ViGEmBus](https://github.com/nefarius/ViGEmBus) | Its maker has retired it. It is a driver in the core of Windows that nobody repairs. The owner wants no unmaintained parts |
| [LizardByte's new driver](https://github.com/LizardByte/libvirtualhid) | Each person who streams needs a paid licence, and [the driver checks it online](https://app.lizardbyte.dev/2026-08-16-introducing-libvirtualhid-and-virtual-hid-driver/) |
| [HIDMaestro](https://github.com/hifihedgehog/HIDMaestro) | Signs its driver on the computer, with a certificate that it makes the computer trust. It needs administrator rights |
| A driver of our own | Has to be signed the way Microsoft asks, and maintained by us |
| Linux | Built into the system, as `uinput`. Opening it to normal programs also lets them type and click. So the system opens it and hands it to the small program, which then locks itself in. A [flaw with made-up devices](https://korben.info/en/libinput-fake-gamepad-root-access-flaw-fix.html) was fixed in 2026. The hosting guide asks for a system with that fix. No single version number fits, because each system repairs its own |

- **A [trial on Linux](https://github.com/Sinoffate/null9/pull/682) worked:** games see an ordinary gamepad, and
  a press takes less than 1 ms on the computer.
- **The app can know which window is in front,** as a [second trial](../../tests/front-window/README.md)
  found: on KDE for every game, and on GNOME for games that go through X11, which most do. Under Wayland,
  GNOME doesn't tell when one of its own menus, its command box or probably a password question is open over
  the game. `security-engineer` accepts that while the friend's device is only a gamepad, the person
  who streams can stop it by hand at any time, and the app tells them about it. Until someone has
  [tried it with Steam](../../tests/front-window/README.md#the-gap-on-gnome), which can turn a gamepad into
  keys, it stays paused on GNOME too. On other desktops it stays paused.
- **Works today:** Steam's own
  [Remote Play Together](https://store.steampowered.com/remoteplay) does this for local multiplayer
  games from Steam, for free.
- **Anti-cheat programs** can take a made-up gamepad for cheating. The app has to say so.
- **Left out:** keyboard and mouse, controlling the computer, and playing from a phone.

## What is agreed, and what is not known

`security-engineer` answered on 30 December 2026, and the conditions are in the sections above. The new
build of the media library and the playing of clips each need a full review when they are built.

Not known yet:

- **Only the made-up gamepad was tried.** What this page says about drivers and Steam comes from their own pages and
  one news article, some of them read as stored copies.
- **How much upload** the extra full pictures for clips cost.
