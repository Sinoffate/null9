# Screens for small games and secret roles

**Status:** Proposals for release 0.5.4
([#578](https://github.com/Sinoffate/null9/issues/578)). The project owner agreed to the
[plan](../plans/more-game-nights.md#goes-with-054-the-table), and has not seen these screens yet. Where things
are found comes from the map in [pull request 675](https://github.com/Sinoffate/null9/pull/675),
which is still in review. What the screens added is listed under [beyond the plan](#beyond-the-plan).

The rules from [main screens](main-screens.md) and [game nights](game-night-screens.md) hold here
too. Draw and guess is not here. It follows with the whiteboard.

## Rules for these screens

- **Nobody is put into a game.** Everyone is asked, and "Not now" needs no reason.
- **The call stays the call.** A game never covers mute, deafen, leave, "Encrypted" or a warning, and a
  warning about encryption comes before anything a game asks.
- **Say it in words.** Whose turn it is, who won and who is muted are never shown by a color alone.
- **Nothing is kept.** No points over time, no list of who played, and nobody is told who said no.
- **What a server could read, the app says** where someone types it or agrees to it.

## Where to find them

| What | On a computer | On Android |
| --- | --- | --- |
| Four in a row, the quiz | "Activities" at the bottom of a call's page, "Small games" in the group "Play" | "More" on the page of the call, "Activities" |
| Secret roles | "Activities", in the same group | The same |
| A game that runs | The one large thing on the call's page | At the top of the call's page |

- **Whose turn it is,** the question or the night stands in the row of signs above the large thing.
- **If someone makes a share or something else large,** the game becomes a small tile, and a press on it makes it
  large again. It never takes the place of a share that someone watches.
- **On another page,** the call panel asks when it is this person's turn, one question at a time.
- **While another round is open,** "Small games" and "Secret roles" are dimmed, with the reason, such as "Mako's
  ready check is still open". Someone who is alone in the call reads "You are the only one here".
- **On an older server,** neither entry is there. An older app shows "Mako started a quiz. Update
  Null9 to play".
- **Starting one** takes the permission to write in the channel. Without it, both entries are dimmed, with that
  reason.
- **Ending one** is for whoever started it, and for those who may move members.

![Choosing a small game](desktop-games-choose.png)

A game that needs more people than are in the call is dimmed, and says how many it needs. Draw and guess
gets a line here when it is built, and does not show before.

## Four in a row

For [#707](https://github.com/Sinoffate/null9/issues/707), with the quiz.

![Four in a row, when it is one's own turn](desktop-four.png)

- **Asking:** "Four in a row" asks everyone in the call at once. The first person to press "Play" gets the
  other side. The others watch.
- **Whoever started goes first,** and the other person starts the next game.
- **Playing:** the mouse or a finger picks a column, and the place where the piece would land shows. On a
  phone there is no preview, and one press on a column drops the piece.
- **With the keyboard,** the arrow keys pick a column and Enter drops the piece. The keys 1 to 7 pick a
  column directly. The keys work only while the board has the focus, and a hotkey for talking goes first.
- **The pieces differ in shape:** one side is full, the other has a hole. The last piece has a white ring.
- **"Give up"** ends the game at once and says who won.
- **With reduced motion** a piece is there without falling.
- A screen reader reads "Mako, column 4. Your turn", and each column as what is in it from below.

![When it is one's own turn while reading a channel](desktop-four-elsewhere.png)

If Null9 is not in front, no notification comes for a turn. A game that runs beside another game would
interrupt it again and again. The sign and the call panel are enough.

![Waiting, being asked, watching, won, full, gone, reconnecting, a full column, and without the permission](desktop-four-states.png)

- **Someone who leaves** has a minute to come back. After that the place is free, and anyone else
  can press "Play" and go on from there. If nobody does, the round ends after 10 minutes without a
  move.
- **A press while the connection is lost** does nothing, and the app says so.

| From | What |
| --- | --- |
| The server | Who plays, the board, whose turn it is, and the end with the four that won, live for the people in the call |
| | Whether this person may play, and end the game |
| | A refusal with its reason: not your turn, the column is full, the place is taken |

## Quiz

![Writing a quiz](desktop-quiz-make.png)

- **One person writes the questions and asks them.** They don't answer.
- **Up to 30 questions,** each with 2 to 4 answers and one that is right. A question has up to 200 characters, an
  answer up to 80. Empty answers are left out.
- **What was typed stays on this device,** also when Null9 closes, until the person deletes it. So a quiz
  can be written days before.
- **"Start the quiz"** is dimmed until every question is complete, and the line beside it leads to
  the one that is not.
- **The window says who can read it:** everyone in the call, and whoever runs the server.
- On Android the list of questions is one page and each question another.

![Answering in a quiz](desktop-quiz.png)

- **Nobody has to join.** Whoever presses an answer takes part. The keys A to D or 1 to 4 do the same while
  the quiz has the focus.
- **An answer can be changed** until the time is up. The app shows how many have answered, and never who
  is missing.
- **When everyone has answered,** the time ends early, but not in the first 5 seconds.
- **The right answer is not sent to anyone's app** before the time is up, except to the one who asks.

![The answer, for whoever asks, the end, nobody answered, coming later, gone, reconnecting, without the permission, and empty](desktop-quiz-states.png)

- **How many took each answer** is shown, and not who. Someone can say it aloud if they like.
- **One point for each right answer.** Being fast counts nothing, so that a slow connection, a screen reader or a
  long word costs no points.
- **Whoever asks sets the pace** with "Next question".
- **At the end** everyone who answered is in the list with their points. It goes away when it is closed, and is stored
  nowhere.
- A screen reader reads the question, then the answers, then "10 seconds left". After that it reads the right
  answer and whether this person had it.

| From | What |
| --- | --- |
| The app of whoever asks | All questions and which answers are right, when the quiz starts |
| The server | The open question with its answers and its time, live for the people in the call |
| | How many have answered. After the time, the right answer, how many took each, and this person's own points |
| | At the end, the points of everyone who answered |

## Secret roles

For [#708](https://github.com/Sinoffate/null9/issues/708).

![Choosing the roles](desktop-secret-roles-start.png)

- **Whoever starts it leads the game** and doesn't play. Null9 deals roles and collects what people pick at night. It
  knows no rules, so somebody has to say what happens.
- **It opens with an example:** 2 werewolves, 1 seer and villagers. Afterwards it opens with what this person used
  last, which is kept on the device.
- **A role** has a name of up to 30 characters and a number. Two choices belong to it: whether those who have it
  know each other, and whether they pick a name at night.
- **"Everyone else"** gets the last role, so that the numbers always fit however many people join.

### Joining

![Being asked to join, with what the game can do](desktop-secret-roles-join.png)

- **What the game can do stands above "Join the game",** the same every time and for everyone. It can't be
  folded away or turned off. Nobody can join without this page.
- **On another page,** the call panel says "The game can mute you at night" and has "Read more", which
  leads here. It has no button to join.
- **It also says who can see what:** whoever leads sees every role and every pick, and whoever runs the server
  could.
- **"Not now"** closes it for this person. The sign in the row stays, so that they can still join
  until the roles are dealt. Whoever leads sees only who has joined.
- **Someone who comes into the call later** can join before the next game.
- **"Deal the roles"** waits until there are enough people.

### By day

- **The role stays covered** until its owner presses "Show", and covers itself after 10 seconds. Others may
  look at the same screen.
- **While someone shares a screen or streams,** it is covered at night too, and "Show it anyway" says why. The app can't know
  whether the shared window is its own.
- **Whoever leads** has "Start the night" and the list of roles. In the menu of a player are "Is out of the game",
  "Still plays" and "Take out of the game". Someone who is out stays in the game and picks nothing at night. Everyone
  sees who is out, and not which role they had.
- **A long discussion doesn't end the game.** By day, the 10 minutes without a move don't count while whoever leads is
  in the call. The game ends when they end it, or a minute after they are gone.

### At night

![The night, for a werewolf](desktop-secret-roles-night.png)

- **The server mutes everyone who joined,** whatever their role is. It takes the right to send sound from all of
  them at once, so also from the soundboard, whispers and the sound of a shared screen. Pictures go on.
- **Four places say so,** on every page of the app at least the first two:
  1. The call panel, in red, "Muted by the game, 3:12 left". On a phone it is "Game muted you".
  2. The button for the microphone, which says "Unmute".
  3. The page of the game.
  4. The person's name in the list, for everyone.
- **Everyone can unmute at any moment,** also in the middle of a night. "Unmute" or its hotkey asks in the call
  panel, "Unmute and leave the game?", and one more press does both. Without the question, a press out of habit
  would end the game for this person and be heard by all. The server always accepts it. Only a mute by a
  moderator would stay.
- **"Leave the game"** is on the game's page and in the call panel. It asks nothing and ends the game's mute at
  once. The person stays in the call, and is muted until they unmute.
- **Pressing a name** picks it, and another press changes it, until the night ends. People who know each
  other see what the others of their group pick.
- **Someone who picks nothing** has the same page with "You have nothing to pick tonight". Nobody learns who is
  picking, not even that someone is.
- **Whoever leads is not muted** and can tell the story. They have no role, so this gives nothing
  away. People who didn't join are not muted either.
- **Outside the window:** the notification of the call on Android and the overlay say "Muted by the game"
  too. A talk key sends nothing while it lasts, and brings the same question.

![Muted by the game while reading a channel](desktop-secret-roles-elsewhere.png)

![The night, for whoever leads](desktop-secret-roles-lead.png)

- **Whoever leads sees every role and what is picked.** Nobody else's app gets this list. While they share a
  screen, it is covered in the same way as a role.
- **"End the night"** is one press. Nothing waits for people who have not picked.

### After the night

- **Everyone stays muted until they unmute themselves.** "Unmute" is on the page of the game and in its usual place, and
  the hotkey works again. Someone who talks by holding a key only has to hold it.
- **Someone who had muted themselves before** is not asked to unmute.
- **A mute by a moderator** stays, with who did it. The end of the night never ends it.
- **A night ends by itself** after 5 minutes, or when the app of whoever leads has been gone for 30
  seconds. It says which of the two it was. The game then waits a minute for whoever leads, and ends without them.
- **If the server restarts,** the game and its mute are gone. The app keeps the person muted,
  as after any other night.
- **At the end** everyone who played reads all roles. Then they are gone from the server too.

![The day for whoever leads, covered, shown, a villager, sharing a screen, after the night, a moderator's mute, ended early, asking, not playing, the end, left, asked elsewhere, and without the permission](desktop-secret-roles-states.png)

- **Someone without the permission to speak** can't join, because the game is played by talking.
- A screen reader reads "The game muted you. Night 1, up to 5 minutes" at once, before anything else, and "The night is over. You are
  still muted" at its end. It reads a role only after "Show".

| From | What |
| --- | --- |
| The server | That a game asks for people, with its roles and numbers, who leads and who has joined |
| | This person's own role, and who shares it if they know each other. Never that someone else has something hidden |
| | That the game mutes this person, when that ends at the latest, and how it ended. Apart from a mute by a moderator, so that both can be there |
| | To those who may see it: what was picked. To whoever leads: all roles and all picks |
| | At the end, all roles to those who played |
| The device | Whether this person had muted themselves, and whether they share a screen |

## On Android

![Choosing a game, four in a row, a quiz, and the own turn on another page](android-games.png)

![Being asked to join, by day, the night, and after the night](android-secret-roles.png)

- **The game stands at the top** of the call's page, and the people below it. The board is as wide as the
  phone, so that a column is about 45 pixels wide and as high as the board.
- **Everything is there,** also writing a quiz and leading secret roles.
- **On the locked screen** the notification of the call never shows a role or a name to pick.

## In the other interfaces

"Activities" is one list in the code, so both entries are in each interface without new work. A game opens in the
normal view, with the usual way back. The command line gets `/four`, `/quiz` and `/roles`. "Muted by the
game" stands where an interface shows a mute by a moderator, and "Leave the game" is one press away in
each of them.

## Beyond the plan

These points came up while drawing. `planner` agreed to the first eight on 2026-12-30, and
[pull request 684](https://github.com/Sinoffate/null9/pull/684) brings the plan in line.
`security-engineer` agreed to the first three, on the condition that everyone can unmute at any moment. The
last point is how this page does that.

1. **After a night, everyone stays muted until they unmute themselves.** The plan first said both that nobody's
   microphone opens by itself and that each person is as they were before. For someone whose microphone was open, only one
   of the two can hold. This page keeps the first, as after a mute by a moderator.
2. **Whoever leads doesn't play, isn't muted, and sees every role and pick.** Null9 leaves out the rules of the games, so
   somebody has to know what was picked.
3. **All sound is cut off,** also the soundboard, whispers and the sound of a shared screen. Otherwise a night has a way
   around it.
4. **A role is covered** by day, and while its owner shares a screen.
5. **"Is out of the game"** marks people, so that nobody has to remember it.
6. **In four in a row, someone else can take over** the place of a person who left.
7. **Being fast gives no points** in the quiz, and nobody reads who gave a wrong answer.
8. **By day, secret roles don't end after 10 minutes without a move.** The plan ends every round then, but a
   discussion can take longer.
9. **Unmuting during a night leaves the game.** Someone who talks at night can't go on playing, and nobody is held
   muted.
