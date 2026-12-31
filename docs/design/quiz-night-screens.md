# Screens for quiz nights, bingo and campaigns

**Status:** Proposals ([#828](https://github.com/Sinoffate/null9/issues/828)). The project owner agreed to the
plan in [pull request 849](https://github.com/Sinoffate/null9/pull/849), and has not seen these screens yet.
Where things are found comes from [the map](where-things-go.md). What the screens added is listed under
[beyond the plan](#beyond-the-plan).

The rules from [small games](small-games-screens.md#rules-for-these-screens) and [game
nights](game-night-screens.md) hold here too: nobody is put into a game, a game never covers the call's buttons,
"Encrypted" or a warning, and what a server could read, the app says.

## Where to find them

| What | On a computer | On Android |
| --- | --- | --- |
| Who picks next | "Activities", "Spin a wheel", the tab "Who picks next" | "More", "Activities", then the same |
| Quiz with a buzzer | "Activities", "Small games", "Quiz", "First to press" | The same |
| Bingo | "Activities", "Small games", "Bingo" | The same |
| Pick and ban | "Activities", the last entry of "Play" | The same |
| Campaign journal | "Games" above the channels, the game, "Journal" | The same |

![Pick and ban in "Activities"](desktop-activities-five.png)

- **Whatever runs** is the one large thing on the call's page, and its sign stands in the row of signs. A share
  that somebody watches keeps its place, and the game is a small tile then.
- **While another round is open,** the entries are dimmed, with the reason. The journal and "Who picks next"
  are no rounds, and always work.
- **Without the permission to write in the channel,** a person can watch, and can't start or play.
- **On an older server** the entries are not there. An older app shows "Mako started bingo. Update Null9 to play".

## Who picks next

For [#830](https://github.com/Sinoffate/null9/issues/830).

![Who picks next, beside the wheel](desktop-next-pick.png)

- **It is the second tab in the window of the wheel,** because both answer who or what comes next. The window opens on
  the tab that was used last in this channel.
- **The sign "Orrin picks next"** is in the row of signs once the list was started and at least two people from it
  are in the call. For the person themselves it is yellow and says "You pick next". No notification comes.
- **"Orrin has chosen"** is for everyone in the call, because the one whose turn it is may be busy starting
  the game. It asks for the name of the game or film, which can stay empty. For 10 seconds everyone can undo it.
- **"Pass"** is only for the person themselves. The next one gets the turn, and whoever passed is first again after
  this call.
- **Whoever is not in the call** keeps their place, below the others. Someone new to the list starts at the end.
- **"Mako chose this time"** in the menu of a row is for when somebody else chose after all.
- **"Take me off the list"** deletes what the list has about this person at once, and nobody else can put them back. In the
  menu of a row, someone else can be taken off too, for example after they left the group.
- **The window says who can read it.**

![One's own turn, what was chosen, undo, passing, the menu, starting, off the list, alone, without the permission, not saved, and pressed twice](desktop-next-pick-states.png)

- **At the start** everyone in the call is on the list. Nobody has waited yet, so the server picks the first one by chance.
- **Whoever comes into the call later** is asked nothing. "Put me on the list" is in the window.
- **Deleting an account** or the channel deletes what is there about it.

| From | What |
| --- | --- |
| The server | For each channel: who is on the list, the day of their last turn, and what they chose then |
| | Who is next out of the people in the call, live, and whether this person may change the list |
| | Who took themselves off, only so that nobody puts them back |
| | A refusal when someone else was faster |

## Quiz with a buzzer

For [#831](https://github.com/Sinoffate/null9/issues/831), after the quiz of
[#707](https://github.com/Sinoffate/null9/issues/707).

![Two ways to play a quiz](desktop-quiz-ways.png)

"Quiz" is one line in "Small games". The second page asks how to play: "Everyone picks an answer" is
[the quiz that is drawn already](small-games-screens.md#quiz), and "First to press" is this one.

![Writing the questions and making teams](desktop-quiz-host-make.png)

- **Up to 30 questions,** as in the other way to play. A question typed for one is there for the other too.
- **The answer is a note for whoever asks.** It never leaves their device.
- **Alone or in teams.** Teams can come from the team splitter, and people can be dragged or moved with
  their menu.
- **Without any question** the quiz can start too. Someone who reads from a book needs only the buzzer.

![The buzzer is open](desktop-buzzer.png)

- **One large button.** A press with the mouse, a finger, Space or Enter counts, while the quiz has the
  focus. A press while the message box has the focus types a space.
- **A hotkey** can be set under "Hotkeys". None is set at first. It does nothing while no buzzer is open.
- **The buzzer never opens a microphone.** Whoever was first and is muted sees "Unmute" beside it.
- **"The first press that reaches the server counts. A slow connection is a small disadvantage."** stands below the
  buzzer, for everyone.
- **The question shows only if the host showed it.** Otherwise it says "Mako is reading it out".
- The sound of the buzzer is one of the app's own, and follows the settings for sounds.

![For whoever asks, someone pressed first](desktop-quiz-host.png)

- **The host opens the buzzers** for each question. An early press does nothing and costs nothing.
- **"Right"** gives the points and leads to the next question. **"Wrong"** opens the buzzers again for the others.
  The person who was wrong, or their whole team, waits for the next question.
- **Points can be corrected** with plus and minus at any time.
- **"Show the question to everyone"** sends this one question to the server, and the window said before who can read it.
- **While the host shares a screen,** the answer is covered, with "Show it".
- **The names of the others** who pressed after the first are not shown. Only the first counts.

![Waiting, first, muted, someone else, wrong, right, the host, teams, the end, gone, reconnecting, elsewhere, without the permission, and the hotkey](desktop-buzzer-states.png)

- **On another page** the call panel has the buzzer too, one press as well.
- **If the host is gone,** the quiz waits a minute, and then ends with the points so far.
- **If the first person leaves** before they answered, the buzzers open again for the others.
- **A press while the connection is lost** is not sent later.
- **At the end** the points show until they are closed. They are stored nowhere.
- **A screen reader** reads "Buzzer open", then "You were first" or "Tess was first". With reduced motion, the button doesn't
  move.

| From | What |
| --- | --- |
| The device of the host | All questions and answers. A question goes to the server only with "Show the question to everyone", an answer never |
| The server | Who hosts, the teams, the number of the question, whether the buzzers are open, and who was first, live for the people in the call |
| | Who waits until the next question, and the points |
| | A refusal: too early, someone else was first, or this person waits |

## Bingo

For [#832](https://github.com/Sinoffate/null9/issues/832).

![Writing a list for bingo](desktop-bingo-make.png)

- **One line for each thing,** up to 100 lines of up to 40 characters, so that each fits its field. A card of 3 by 3 needs 9 lines, 4 by 4 needs 16
  and 5 by 5 needs 25. With fewer, "Deal the cards" waits and says how many are missing.
- **"Save the list"** keeps it on this device. The cards are shuffled by the server, a different one for each person.
- **"Also for my stream"** is there only while this person streams or shares. It is off at first.
- **Without a call,** bingo starts from "Activities" beside the preview of one's own stream. It is then for the viewers, and the
  switch is not there.
- **The window says who can read the list:** everyone who plays, and whoever runs the server.

![A bingo card in a call](desktop-bingo.png)

- **Everyone is asked,** and gets a card with "Give me a card". Someone can still come in later, with an empty one.
- **A press marks a field,** and another press takes it back. A marked field has a check, not only a color.
- **The small number** says how many people marked the same thing. Who it was, the app doesn't say.
- **"Bingo!"** turns yellow with a full line, across, down or from corner to corner. Nobody else learns that
  somebody has one before they press it.
- **Then everyone sees that one line,** and never the rest of the card. The group talks about it, and whoever dealt the cards
  presses "It counts" or "Not yet, go on".
- **"Show as a list"** has the same fields as rows with their text. Screen readers and very large text get it by themselves.
- **With the keyboard,** the arrow keys go from field to field, and Space marks one.

![Being asked, a full line, someone has bingo, whoever dealt, a winner, not yet, as a list, too few lines, coming later, two at once, gone, reconnecting, beside a film, without the permission, and the stream ended](desktop-bingo-states.png)

- **If whoever dealt is gone** for a minute, someone else can say whether a line counts.
- **Without a connection** the card can still be marked, and the marks are sent later. "Bingo!" waits for the connection.
- **It ends** when it is closed, or 10 minutes after the last mark of anyone. Nothing is kept.

### Beside a film or a stream

![Bingo beside a stream, with a prediction, reactions and a counter](desktop-bingo-stream.png)

- **Nothing of it is ever on the picture.** The counter keeps its corner, and reactions float up at the other side.
- **It stands beside the picture, above the chat.** One block is open at a time. If a prediction runs too, the
  second is a single line with what matters most, such as "Closes in 0:42". A press opens it and closes the
  other.
- **A new block never opens over one that is in use.** It comes as a line. If nothing else is there, it
  opens by itself.
- **The chat keeps room** for at least three messages and the box. In a small window, both blocks are
  lines, and "Show large" opens the card over the chat until it is closed.
- **A card of 5 by 5** is always a line first and opens large, because its fields would be too small.
- **People who only watch** see their own card and the numbers. They don't get the names of who plays. Only when
  someone presses "Bingo!", everyone who plays sees that name and that line.
- **When the stream ends,** its viewers no longer play. The people in the call go on.
- **In "Watch together",** the card is in the same place beside the film.

| From | What |
| --- | --- |
| The server | The list, this person's own card, and the number of marks for each thing, live. Never whose marks they are |
| | How many play, who called, their line, and whether it counted |
| | To people who watch: the same, but no list of players |
| The device | The saved lists |

## Pick and ban

For [#833](https://github.com/Sinoffate/null9/issues/833).

![Setting up pick and ban](desktop-pick-ban-make.png)

- **Names are typed once,** one on each line, up to 200, and saved on this device. We ship no lists.
- **Teams** come from the team splitter, a match of a tournament, or "Shuffle". People can be moved by hand. Someone in neither
  team watches.
- **One person in each team decides.** "Change" picks another one.
- **The order** follows from how many maps are played, and can be changed step by step. The
  steps say "The team that begins" and "The other team", because the coin decides later which one that is:

| Play | The order, with seven names |
| --- | --- |
| 1 map | Six bans in turn, and the last one is played |
| 3 maps | Ban, ban, pick, pick, ban, ban, and the last one |
| 5 maps | Ban, ban, four picks in turn, and the last one |

With more names, more bans come first. With fewer than the order needs, "Toss the coin" waits, and says what is missing.

![Pick and ban, when it is one's own turn](desktop-pick-ban.png)

- **"Toss the coin"** lets the server pick who begins. The first step starts 5 seconds later.
- **A press on a name only chooses it.** "Pick Cold Storage" does it. So nobody bans a map by accident.
- **One's own team sees which name is chosen,** and the other team doesn't, before it is done.
- **Banned and picked names** differ by a sign and by words, not only by color.
- **The sign in the row** says "Team 1 bans, 0:18", and in yellow "Your turn, 0:18".
- **When the time is up,** the server takes one of those that are left by chance, and says so.

![The start, talking in the team, the other team, time up, the end, gone, too few names, the order, elsewhere, reconnecting, too late, and without the permission](desktop-pick-ban-states.png)

- **If the person who decides is gone,** the time stops for up to a minute. Then a teammate can press "I will decide",
  and the step starts over with its full time.
- **Without a connection** the time goes on, because the server keeps it.
- **"Post in a channel…"** at the end asks which one. Otherwise nothing is kept.
- **A screen reader** reads "Your turn. Pick a map, 30 seconds", each choice of the other team, and "10 seconds left".

| From | What |
| --- | --- |
| The server | The names, the teams, who decides, the order, whose step it is and until when, and each choice, live |
| | To one's own team: which name is chosen right now |
| | A refusal: not your turn, gone already, the time was up |
| The device | The saved lists of names |

## Campaign journal

For [#834](https://github.com/Sinoffate/null9/issues/834), after the
[game shelf](game-shelf-screens.md).

![The journal on the page of its game](desktop-journal-shelf.png)

- **"Add a journal…"** is in the menu of a game on the shelf, for people who may edit the shelf. They choose its roles.
  A game can have several, one for each campaign.
- **The card "Journal"** shows only to people who may read it.

![The journal for the game master](desktop-journal.png)

![The same page for a player](desktop-journal-player.png)

- **"Last time" is open first,** with the newest evening on top.
- **Pages for the game master only** have a lock and the name of the role. A player's page has no trace of
  them: no gap, no number and no "changed" date.
- **Names of people, places and quests** below an entry lead to them. A name that only the game master can
  read doesn't show to others, also not as an empty place.
- **While the game master shares a screen or streams,** their own pages are covered. The app can't know
  whether the shared window is its own.

![People and places](desktop-journal-who.png)

![Open and finished quests](desktop-journal-quests.png)

- **A quest** is finished with its box, and moves to "Finished" with the day.
- **People and quests** can be for the game master only too.

![Writing an entry that only the game master can read](desktop-journal-write.png)

- **The page says who will be able to read it,** by name and number, before it is saved. Whoever runs the
  server can read all of it, and the app says so.
- **"Only the game master" is there** only for people with that role. A new entry of theirs starts with what they chose last.
- **What was typed stays on the device** until it is saved.

![Adding a journal, empty, without the permission, opening and closing an entry, covered, in an event, changed by two people, not saved, offline, and deleted](desktop-journal-states.png)

- **Opening an entry to everyone** asks first, because it can't be unread. Its earlier versions become readable
  too, and the question says so.
- **Closing one** says how many people could read it until now.
- **An event can link to it.** "Last time" is then in the event and its reminder, for people who may read it.
- **A link without the permission** says "There is nothing here", the same as for an entry that doesn't exist.
- **If two people changed the same entry,** the second one is asked. The other text is under "Earlier versions".
- **Earlier versions and deleted entries** stay for 30 days, for people who may write. Those of a closed page are only for the game master.
- **Writing here gives nothing else** of the shelf, and no passwords.

| From | What |
| --- | --- |
| The server | The journals that this person may read, with their entries, people, places and quests. Nothing that they may not read, and no sign of it, also not in counts, search, live changes or who changed something last |
| | Whether this person may write, change the roles, or write for the game master |
| | Who will be able to read an entry, before it is saved |
| | A refusal when someone else changed the entry meanwhile, with the new version |

## On Android

![Who picks next, the sign, one's own turn, and starting the list](android-next-pick.png)

![Two ways to play, the buzzer, being first while muted, and the host](android-buzzer.png)

![Writing a list, a card, beside a stream, and a full line](android-bingo.png)

![Setting up, picking, on another page, and the end](android-pick-ban.png)

![Last time, people and places, quests, and writing](android-journal.png)

- **Everything is there,** also hosting and writing. Mute, deafen, leave and "Encrypted" stay below each page.
- **The buzzer** is a large round button in reach of the thumb. The volume keys do not press it.
- **Beside a stream,** both blocks are lines at first, so that the chat has room. An open card takes the
  place of the chat, and the picture stays above it.
- **A card of 5 by 5** has fields about 68 wide on a phone, with the text in full after a long press. "Show as a list"
  is beside it.
- **On the locked screen** nothing of a game shows.

## In the other interfaces

"Activities" and the signs are one list each in the code, so every interface gets the entries without new work. A
game and the journal open in the normal view, with the usual way back. The command line gets `/next`, `/quiz`,
`/bingo`, `/pick` and `/journal`, and the buzzer is Enter on an empty line while one is open.

## Beyond the plan

These points came up while drawing. They are proposals by `ux-engineer`, and the owner has not seen them.

1. **Anyone in the call can say that someone has chosen,** with "Undo" for everyone. Passing is only for the
   person themselves.
2. **Whoever hosts a quiz doesn't play,** in both ways to play it.
3. **A wrong answer counts for the whole team.** Otherwise a large team could guess until it is right.
4. **Whoever dealt the cards presses "It counts",** after the group talked about it. A vote for each line would take longer than
   the film allows.
5. **The app never says who marked a field,** neither to viewers nor in a call.
6. **A choice in pick and ban takes two presses.**
7. **Pages for the game master are covered** while they share a screen, like a secret role.
8. **Someone who streams without a call** has "Activities" beside the preview of their own stream, with the same
   groups and only what a stream can have: prediction, bingo, counter and run timer. It is there only while they are in no
   call, so there are never two of them.
