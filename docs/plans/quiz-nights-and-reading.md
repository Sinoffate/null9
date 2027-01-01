# Quiz nights, campaigns and easier reading

Seven more features that the project owner picked on 30 December 2026. The owner agreed to this plan and
its places the same day. Of [bingo](#bingo) and [pick and ban](#pick-and-ban), the server's part is built, and the
app has the windows, which nothing opens yet. The
[rules for more game nights](more-game-nights.md#rules-for-all-of-them) hold here too.

| Feature | Size | Goes with | Needs first |
| --- | --- | --- | --- |
| [Who picks next](#who-picks-next) | Small | 0.5.1 Game night | The [wheel](https://github.com/Sinoffate/null9/issues/567), whose window it shares |
| [Easier reading](#easier-reading) | Medium | Every day | Nothing |
| [Quiz night](#quiz-night) | Medium | 0.5.4 The table | The quiz of the [small games](https://github.com/Sinoffate/null9/issues/707) |
| [Bingo](#bingo) | Medium | 0.5.4 The table | [Rounds](more-game-nights.md#one-shared-part-rounds). On streams, the place that predictions get |
| [Pick and ban](#pick-and-ban) | Medium | 0.5.4 The table | Rounds |
| [Campaign journal](#campaign-journal) | Medium | 0.5.4 The table | The [game shelf](https://github.com/Sinoffate/null9/issues/580) |
| [A look for each server](#a-look-for-each-server) | Small | Make it yours | [Themes that follow the day](https://github.com/Sinoffate/null9/issues/586) |

The idea list called three of these small that are medium here: bingo, pick and ban, and easier
reading.

**Where they go:** [the map of the app](../design/where-things-go.md) allows five entries in each
group of "Activities". So only pick and ban gets an entry of its own, in "Play". Quiz night and bingo
are in "Small games", who picks next is beside the wheel, and the journal is on the "Games" page.

## Who picks next

- **What it does:** Null9 remembers for a channel who chose the last game or film, and says whose turn it is.
- **Whoever waited longest is next,** out of the people in the call. Someone who is away keeps their
  place. New people start at the end.
- **"Chosen"** moves it on. A person can also pass, and then stays next for another evening.
- **The server keeps** the names, the day of each person's last turn, and what they chose last.
- **Each person can take themselves off the list,** and it goes with their account.
- **Left out:** votes, which the game night vote does, and reminders.

This is not the list of turns from [dice and tabletop](game-nights.md#dice-and-tabletop),
which goes away after the evening.

## Easier reading

- **What it does:** more space between letters, words and lines, in three steps, and a choice of font.
  Both work for messages only, or for the whole app.
- **Space comes first on the page, and the font second.** A
  [summary of studies from 2026](https://strathprints.strath.ac.uk/97732/) found no reliable effect of
  fonts made for dyslexia. In a [study with children who have
  dyslexia](https://pmc.ncbi.nlm.nih.gov/articles/PMC3396504), more space halved their mistakes. Some people
  still read better with such a font, so the app offers one and promises nothing.
- **The widest step** reaches what the [web's accessibility
  rules](https://www.w3.org/WAI/WCAG22/Understanding/text-spacing) ask pages to bear: lines of 1.5 times the
  size of the letters, and 0.12 times more between letters.
- **The font:** [OpenDyslexic](https://opendyslexic.org/), which is free under the same licence as the fonts we
  have. The app's own font, Atkinson Hyperlegible, was already made to tell letters apart, and stays the
  normal one.
- **It belongs to the person, not to a theme.** No theme, server or time of day changes it, and it is never
  shared with a theme.
- **In other interfaces** it counts for messages. With "the whole app", it also replaces their lettering.
- **Medium, not small,** because every page has to be checked with the widest text.
- **Left out:** fonts from the person's own computer.

## Quiz night

The small games have a quiz where everyone picks one of a few answers. Quiz night is a second way to
play it, like a show.

- **What it does:** one person hosts and reads out their questions. Everyone else has a large buzzer. The
  first to press gets to answer aloud, and the host says right or wrong. After a wrong answer, the
  others can press again.
- **The host gives points,** and can correct them. People can play alone or in teams.
- **Who was first:** the server goes by whose press reached it first. Someone with a slow connection has a small
  disadvantage, and the app says so. Trusting each app's own clock would let people cheat.
- **The buzzer** can also be a hotkey. None is set at first. It opens no microphone.
- **The questions stay on the host's device.** The host can show one to everyone, and only then does the
  server get it.
- **It lasts** as long as the host is in the call, and ends a minute after they are gone. Nothing is kept
  afterwards.
- **Pictures and music** can be shown with what exists, such as sharing a window or the soundboard.
- **Left out:** ready-made questions, and points over several evenings.

## Bingo

- **What it does:** the group writes a list of things that are bound to happen in a film, a stream or an evening.
  Each person gets a shuffled card of 3 by 3, 4 by 4 or 5 by 5. The first full line wins.
- **People mark their own card.** Others see how many have marked the same thing. When someone calls
  "Bingo", everyone sees their line, and the group decides whether it counts.
- **Where:** in a call, also while watching together, and on a stream for everyone who watches.
- **A list can be saved** on the device and used again.
- **Whoever runs the server can read the list,** and the app says so.
- **Left out:** Null9 noticing by itself that something happened, and prizes.
- **Still to come:** in the app, the entry in "Activities", the live round, and the block beside a film or a
  stream. They need the app's part of rounds.

## Pick and ban

- **What it does:** two teams take turns to ban and pick maps or characters. Everyone sees what is
  left, whose turn it is and how much time they have.
- **One person for each team decides.** The server tosses a coin for who begins.
- **The order** is ready for one, three or five maps, and can be changed.
- **When the time is up,** the server chooses at random. Each step has 30 seconds at first.
- **The names are typed once** and saved on the device, up to 200. We ship no lists, because games
  change theirs all the time.
- **Teams** can come from the [team splitter](game-nights.md#team-splitter) or a match of a
  [tournament](game-nights.md#tournament-brackets).
- **At the end** the result can be posted in the channel. Otherwise nothing is kept.
- **Left out:** pictures of maps, choosing in secret, and setting up the game itself.
- **Still to come:** in the app, the entry in "Activities", the live round, teams from elsewhere, and posting
  the result. They need the app's part of rounds.

## Campaign journal

- **What it does:** a page for a long campaign with three parts. "Last time" has an entry for each evening.
  "Who is who" has people and places. "Quests" has open and finished ones.
- **Where:** on the game's entry on the "Games" page. A tabletop campaign gets an entry there too.
- **Who reads and writes:** roles, chosen for each journal. Writing in it does not take the permission to edit
  the shelf, because that one also shows passwords.
- **Pages for the game master only** are possible. Like closed sections of the shelf, the server never sends
  them or a sign of them to others.
- **An event can link to it.** Then its reminder leads to "Last time".
- **Earlier versions stay for 30 days,** as on the shelf.
- **People write it themselves.** Null9 never makes it from the sound of a call.
- **Left out:** character sheets, the rules of particular games, and two people writing in the same
  entry at once.

## A look for each server

- **What it does:** a person can choose a theme for each server. The app changes to it when they open that
  server.
- **What changes** is the colors, the backdrop and the corners, as with themes for day and night. The side of the
  channel list, the spacing and the text size stay, so nothing jumps.
- **Settings, direct messages and servers without a choice** have the person's usual theme.
- **With themes for day and night,** a server's own theme wins. For a server, one can choose a pair too.
- **During a call on another server,** the look follows the server that is open. The call panel names
  the server of the call, as today.
- **Nobody can change it for others.** The themes that a server shares are offered first, and each person
  chooses.
- **It is one more sign, never the only one.** The name of the server stays where it is.
- **It is kept on the device,** and with [settings on all
  devices](https://github.com/Sinoffate/null9/pull/556) on, on the others too.
- **Left out:** a server that sets a look for its members, and changing the whole interface for a server.

## Not known yet

- **Nothing was tried.**
- **`security-engineer`** has not seen this. The questions are the closed pages of the journal, and
  what bingo shows to people who only watch a stream.
- **How well OpenDyslexic fits** the app's rows and buttons, and how much larger it makes the app.
