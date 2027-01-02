# Shared saves, looks and extensions

Six more features that the project owner picked on 30 December 2026. The owner agreed to this plan
the same day. **Of shared saves, the [server's part](../server-api.md#shared-worlds) and the
[unpacking](../security-model.md#shared-saves) are built, but no screens yet.** Each feature gets its issues when its turn comes. The
[rules for more game nights](more-game-nights.md#rules-for-all-of-them) hold here too.

| Feature | Size | Goes with | Needs first |
| --- | --- | --- | --- |
| [Shared save games](#shared-save-games) | Medium | 0.5.2 Home server | The [game shelf](more-game-nights.md#game-shelf) |
| [Shared counters](#shared-counters) | Small | 0.5.3 Memories | Nothing new |
| [Game night recap](#game-night-recap) | Medium | 0.5.3 Memories | Events, the photo wall and the quote book |
| [Name effects, frames and banners](#name-effects-frames-and-banners) | Medium | Make it yours | Drawings by `ux-engineer` |
| [Themes that follow the day](#themes-that-follow-the-day) | Small | Make it yours | Nothing new |
| [Extensions](#extensions) | Large | Later, after 0.6.0 | A trial. `security-engineer` agrees with the shape |

## Shared save games

- **What it does:** a game on the shelf can have shared worlds. Someone presses "Take it", gets the
  newest save, plays, and presses "Give it back". Meanwhile the others see who has it, and since when.
- **Nobody overwrites anyone.** Only the person who has it can give back a new save. The server checks
  that it builds on the newest one. Anyone else can only keep theirs as a copy next to it.
- **If someone forgets:** they are reminded after a day. Someone who may edit the shelf can release
  the save. What that person gives back later becomes a copy.
- **The last 5 saves stay,** and each can be made the newest again. So do the last 5 copies. Older
  ones are deleted. A game that is taken off the shelf loses its saves at once, and the app says so first.
- **A few words** can go with a save. Someone who took the world and didn't play can say so, and then
  nothing is sent.
- **Where a save lives:** each person picks the folder once on each computer. Null9 looks in no other
  place, and first puts aside what was there. The last 3 folders that were put aside stay. Whole
  drives, home folders and folders of the system can't be picked.
- **A save from someone else is a stranger's file.** The [conditions of
  `security-engineer`](https://github.com/Sinoffate/null9/pull/562) for unpacking it:
  - Nothing can land outside the chosen folder. Names that lead elsewhere, links and special files are
    refused, and the app checks each final place before it writes.
  - There are limits on the number of files, the size of each and of all, and how far they were
    packed.
  - Null9 never starts anything from it.
  - It unpacks into a new folder first, and puts aside what was there.
  - Names of files are checked for what the system and the screen can show safely.
  - The app says which member made the save, and that a game could still be harmed by a bad one.
- **Who may:** roles, as for a section of the shelf. Whoever sees a world may take it.
  People who may edit the shelf see every world, because they can release and delete them.
- **Size:** the server's limits for files hold, which are 100 MB for a file at first. Larger worlds
  need a host who raises that.
- **On computers only.** Phones see who has the save.
- **Left out:** noticing by itself that a game ended, saves in a game's own cloud, and merging two
  saves.

## Shared counters

- **What it does:** a named number in a channel, such as deaths or wins. Anyone who may write there
  presses plus or minus. It shows who changed it last, and that person can undo it.
- **A hotkey** can count while a game is in front. None is set at first.
- **On a stream:** the person who streams can choose one counter. Null9's apps draw it at the edge of
  the picture for everyone who watches, and each viewer can hide it. For OBS, the app can keep the
  number in a small text file that OBS shows.
- **The server keeps** the name, the number and who changed it last. No history.
- **Limits:** 20 in a channel. Someone with `manage_messages` can remove one.
- **Left out:** counting by itself from a game, and comparing people.

## Game night recap

- **What it does:** the morning after an event, a card in its channel says what the group played and
  shows the pictures, clips and quotes from that evening.
- **Who was there:** only people who said yes to being in recaps. It is off at first, because the
  server keeps no list today of who was in a call. The card says "and others" without a number.
- **Everyone sees only what they may see.** A picture or quote from a channel that someone can't open
  is left out for them, and nothing says so.
- **Games** count only for people who also
  [show which game they play](../security-model.md#which-game-someone-plays).
- **Anyone can take out what is about them,** also later. Deleting a picture or quote takes it out of
  the recap too.
- **Who makes it:** the server, without any AI. The person who made the event can turn it off for that
  evening.
- **Left out:** recaps of calls without an event, and anything that was said.

The idea list called this small. The rules about who sees what make it medium.

## Name effects, frames and banners

- **What it does:** a color or gradient for one's name, a frame around the picture, and a banner on the
  profile. **Free for everyone, always:** no shop, no levels, nothing to unlock.
- **Effects and frames come from a list in the app,** drawn by us. A banner can be someone's own
  picture, checked in the same strict way as [shared themes](../security-model.md#shared-themes).
- **Names stay readable.** The app corrects a color that is too weak on the reader's background. A
  name never moves in a list, only on the profile.
- **Nobody can look like someone else.** The color of a role keeps its place, and a chosen name color
  shows only where no role color does. No effect looks like a sign for encryption, a warning or a
  moderator. The screens that compare codes show plain names.
- **Each person can turn off** the effects of others. They are off for people who want less motion or
  more contrast.
- **A moderator can remove** a banner on their server.
- The idea list called this small. The banner and the drawings make it medium.
- **Left out:** frames that people draw themselves.

## Themes that follow the day

- **What it does:** a person picks two themes, one for the day and one for the night. They change at
  times that the person sets, or when the system changes between light and dark.
- **Null9 never asks where someone is,** so there is no "at sunset". A system that knows can do it.
- **If the system does not say** whether it is light or dark, which can happen on Linux, the times are
  used.
- **It changes between two moments,** never in the middle of typing or while a menu is open.
- **Other interfaces** that have a day and a night of their own can follow it too.
- **It waits** until 3 seconds after the last key, until nothing is pressed or dragged, and until
  every menu and window is closed. It looks once a second, and after a minute every 10 seconds, so
  it can come that much later.
- **Only the colors, the backdrop and the corners change.** The side of the channel list, the
  spacing and the text size are those of the theme for the day, so nothing jumps.
- **Turning it on** puts the theme in use where its background fits. "Daylight" or "Null9 dark" takes
  the other place, with the layout of the theme in use. Turning it off brings back the one theme from
  before, and keeps the two for the next time.
- **On Linux,** "no preference" counts as light, because GNOME says that while it is light. The times
  count only if the desktop gives no answer at all.
- **Front page and Power lines** hide their own button for day and night while they follow the same
  times. It comes back with the choice from before.
- **Left out:** more than two themes.

## Extensions

Small add-ons that people write for Null9. Each says what it may do.

`security-engineer` calls this the riskiest idea so far, and agrees with this shape:

- **It runs in a program of its own,** without keys, network, files or other programs, as when Null9
  [decodes a stream](../decisions/0011-own-build-of-the-media-library.md). Time and memory are
  limited, and each run starts fresh. Nothing is ever loaded into the app itself.
- **It can only do what is on a short list of rights.** People see them before they install it, and can
  take them back. The app reads them from the add-on itself, never from someone's description.
- **There is no way at all to ask for** calls, keys, private messages, sign-in, who is verified, the
  microphone, screens or cameras.
- **First version:** an add-on runs only when a person uses its command or button. It sees only what
  they give it, the text they typed or the words of one message. It answers with plain text, which
  they see first and send themselves.
- **It draws nothing.** Its answer stands in a frame with its name, so it can't look like a warning, a
  sign for encryption, or a message from someone else.
- **No network,** so nothing it sees can leave. Other programs that post in a channel come with the
  webhooks and bots of step 6 in the [roadmap](../roadmap.md).
- **Each person installs it for themselves,** from a file or from a list that the owner of a server
  offers. A server can't push one. The app shows its rights and a checksum, and nothing updates by
  itself.
- **On computers first.** Android follows only with the same protection.
- **Left out:** a store, add-ons that run by themselves, and ones that change how the app looks.

- **How it could run:** [Wasmi](https://github.com/wasmi-labs/wasmi) runs WebAssembly without making
  machine code from it, can count and limit the work, and its page names two security audits. Its licence is MIT or
  Apache 2.0. The [trial](../../tests/extensions/README.md) says how that went.
- **For whoever writes one:** a short guide, one example, and a way to try it without a server.

## Not known yet

- **Nothing was tried** but the locked program for extensions.
- **How large real saves are** in the games that the group plays.
- **Whether each Linux desktop tells** the app about light and dark.
