# Club nights and backgrounds

Seven more features that the project owner picked on 30 December 2026. The owner agreed to this plan
the same day. The server's part of the [game club](#game-club) is built. Of the
[run timer](#shared-run-timer), the app has the runner's own, which only they see.
[Backgrounds](../server-api.md#backgrounds) are built, but nobody can report one yet, and the app shows
them only to people who try what comes after 0.5.0. **Nothing else is built.** The [rules for more game
nights](more-game-nights.md#rules-for-all-of-them) hold here too.

| Feature | Size | Goes with | Needs first |
| --- | --- | --- | --- |
| [Who plays what](#who-plays-what) | Small | 0.5.1 Game night | [Ask for players](https://github.com/Sinoffate/null9/issues/551) and [events](https://github.com/Sinoffate/null9/issues/552) |
| [Patch day](#patch-day) | Medium | 0.5.2 Home server | The [game shelf](more-game-nights.md#game-shelf) |
| [Game club](#game-club) | Medium | 0.5.3 Memories | [Spoilers](https://github.com/Sinoffate/null9/issues/607) and the shelf |
| [Friendly predictions](#friendly-predictions) | Medium | 0.5.4 The table | [Rounds](more-game-nights.md#one-shared-part-rounds) |
| [A background for each channel](#a-background-for-each-channel) | Small | Make it yours | Nothing new |
| [Shared run timer](#shared-run-timer) | Medium | Livelier streams | The clock of the [session timer](https://github.com/Sinoffate/null9/issues/555) |
| [Two more interfaces](#two-more-interfaces) | Large | Make it yours | Drawings by `ux-engineer` |

The idea list called three of these small that are medium here: patch day, predictions and the run
timer.

## Who plays what

- **What it does:** when someone asks for players or makes an event, they can add spots, such as two
  healers and a tank. People sign up for a spot, and everyone sees which ones are open.
- **Two people can't take the last spot.** The server decides who was first. Others can stand by, and
  are told when a spot opens.
- **A set of spots can be saved** for a game, so nobody types it twice.
- **Left out:** ranks, and checking what someone really plays.

## Patch day

- **What it does:** when a game that the group chose gets an update, a post in one channel says so,
  with the title of the notes and a link.
- **Where it comes from:** Steam's public
  [news for each game](https://partner.steamgames.com/doc/webapi/ISteamNews), which needs no account
  or key.
- **Which posts count:** some makers tag their updates. We looked at five of the group's games on 30
  December 2026. Factorio and Valheim have new tagged posts. The newest tagged ones of Rust,
  Terraria and Killing Floor 2 are from 2025, 2016 and 2023. So for each game, the group chooses only tagged updates,
  or everything that the maker itself announces.
- **Only games on Steam** at first.
- **Someone has to ask Steam.** We suggest the group's server, every 30 minutes at most, only for
  games that someone chose. Steam then sees the server's internet address and those games, and
  nothing about people. If each app asked, Steam would see everyone's address.
- **Off until the host turns it on,** because the server contacts nobody by itself today. The host is
  told whom it contacts. The address is fixed in the program, so nobody can point it elsewhere.
- **The notes are a stranger's text.** Only the title is used, as plain text. The link can be pressed only if it
  leads to Steam's own pages. Any other shows as plain text.
- **`security-engineer` agreed to this** on 30 December 2026. The conditions are in
  [#814](https://github.com/Sinoffate/null9/issues/814).
- **Left out:** starting the download, and other stores. News from other places is a
  [feature of its own](https://github.com/Sinoffate/null9/pull/560), and both should share the part
  that fetches. These rules then hold for both.

## Game club

- **What it does:** the group picks a game to finish together and splits it into stages, such as
  chapters. A bar shows how far the group is.
- **A place to talk for each stage.** Someone who has not marked that stage as done sees it closed,
  with "Open anyway". This stops slips and hides no secrets, and the app says so.
- **Sharing one's progress is a choice.** Without it, a person counts only as "someone" in the bar,
  and in a group of fewer than 4 not at all.
- **No dates to keep,** and no reminder that someone is behind.
- **The server keeps** each person's stage until the club ends or they leave it.
- **Left out:** reading progress from the game.

## Friendly predictions

- **What it does:** someone asks "Who wins?" or "How long does the boss take?" with 2 to 6 answers.
  People put points on one until it closes. Then the person who asked says what happened, and the
  points are shared out.
- **In calls and on streams.** The owner asked for streams too. There, the person who streams opens
  it, and everyone who watches can join in, also without being in the call. It stands beside
  the picture, with the stream's chat.
- **Everyone starts each evening with the same 100 points,** and they are gone the next day. So
  nobody can lose anything, and there is nothing to save up. A list shows who guessed best that evening.
- **Never money.** Points can't be bought, given away or swapped for anything.
- **Fair play:** nobody sees how others chose before it closes. The person who asks can't take part.
  They can call it off, and then everyone gets their points back.
- **Left out:** lists over months, and betting on people without asking them.

## A background for each channel

- **What it does:** whoever manages a channel gives it one of the app's drawn scenes, or a picture of
  their own, behind its messages.
- **The same strict checks as [shared themes](../security-model.md#shared-themes):** one still
  picture of one narrow kind, at most 1 MB. Text stays readable, and signs and warnings stay on top.
- **Each person can turn it off,** for one channel or all. Then their own theme shows. It is off
  for people who want more contrast.
- **With "Load pictures by themselves" off,** it waits.
- **Changes are in the server's log.** Someone who can see the channel can report the picture.
- **Left out:** moving pictures, and colors for each channel.

## Shared run timer

- **What it does:** a timer with splits, for a speedrun or a time trial. The runner's hotkeys start it,
  split, undo a split and stop. Everyone in the call and everyone who watches the stream sees it, with how far
  ahead or behind the runner is.
- **The runner's own computer measures.** The others follow it through the server, so theirs can be a
  moment late, but the final time is exact.
- **Best times stay on the runner's device.** They can post a run in a channel.
- **Several people can race,** each with a timer of their own that start together.
- **For streams with OBS,** the app shows it in a small window that OBS can take in.
- **Built so far:** the runner's own timer, with its hotkeys, the window for OBS and posting a run as a
  message. In a call it stands beside the people, and beside a shared screen or a camera it is one line.
  Behind the switch "Try what comes after 0.5.0".
- **Still to come:** showing it to the call and to a stream's viewers, which needs the clock of the
  session timer, and races.
- **Left out:** splitting by itself, which would mean reading a game's memory, and files from other
  timers.

## Two more interfaces

- **A starship bridge:** people are crew at their stations, channels are decks, and a stream is on
  the main screen.
- **An arcade hall:** channels are machines, people stand around the one they are in, and a stream
  plays on its screen.
- **The [rules for every interface](../design/main-screens.md#other-interfaces) hold,** such as that the way back, warnings
  and call controls always show. So do the conditions that `security-engineer` set for the others.
- **Our own drawings and sounds,** with nothing from a film, series or real arcade game.
- **They rest** while Null9 is not in front, and stand still for people who want less motion.
- **Each has a version for phones.** They can be built side by side, and are shipped one after the other.
- **Left out:** playable machines. The small games can stand in the hall later.

## Not known yet

- **Nothing was tried,** apart from asking Steam for the news of five games.
- **How many posts** a game's maker announces that are not updates.
