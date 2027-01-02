# Screens for the whiteboard, dice and tournaments

**Status:** Proposals for release 0.5.4
([#573](https://github.com/Sinoffate/null9/issues/573)). The project owner has not seen them
yet. What each part does comes from the plan in
[pull request 549](https://github.com/Sinoffate/null9/pull/549), and where it is found from the map in
[pull request 675](https://github.com/Sinoffate/null9/pull/675). Both are still in review. What the
screens added is listed under [beyond the plan](#beyond-the-plan).

The rules from [main screens](main-screens.md) and [game nights](game-night-screens.md) hold here
too.

## Where to find them

| What | On a computer | On Android |
| --- | --- | --- |
| Whiteboard | "Activities" at the bottom of a call's page, in the group "Together" | "More" on the page of the call, "Activities" |
| Dice and the list of turns | "Activities", in the group "Play". Whose turn it is stands in the row of signs and opens the same | "More", "Activities" |
| Dice in a text channel | `/roll 2d6+3` in the message box | The same |
| Tournaments | The page "Events", tab "Tournaments". "Plan" there has "A tournament…" | The same |
| Boards that were kept | "Kept here" at the top of the voice channel, tab "Boards" | The same |

On an older server, none of these are there.

**On Android,** pages and sheets that open during a call end above the call panel, so that "Mute", "Deafen" and "Leave"
stay in reach. Drawings without that panel show someone who is not in a call.

## Whiteboard

For [#585](https://github.com/Sinoffate/null9/issues/585). `security-engineer` agreed that
the server stores boards, as the [security model](../security-model.md#whiteboards) says.

![Opening a whiteboard](desktop-board-start.png)

- **Only the name is asked,** and it is filled in: "Board", or the name of the picture. A name with four digits or
  more stays out, because cameras name pictures after their time. "Open" is one press away with an empty board.
- **A picture** can be a PNG, JPEG or WebP of up to 10 MB. It goes through the same check as other
  pictures, and loses where it was taken.
- **One board for each voice channel is open at a time.** While one is open, "Whiteboard" in
  "Activities" shows it.
- **For the others in the call** the board appears as a small tile, or as the large thing if nothing else
  is large. It never takes the place of a share that someone watches.

![Drawing together on a map, beside a shared screen](desktop-board.png)

- **"Whoever runs this server can read this board"** stands beside the name the whole time. Nothing
  on the board says "Encrypted". The call panel still does, because it is about voices.
- **Every board has the same size,** 1600 by 900 units, and opens so that all of it shows. The mouse
  wheel or two fingers enlarge it, and each person moves their own view. A picture is
  fitted into it, never stretched.
- **Others** draw live, with their name at their pointer. The name goes away 3 seconds after they
  stop.
- **Strokes have a thin dark edge,** so that every color shows on every picture. The board looks the
  same in all themes, and only the tools around it follow the theme.

| Tool | Key | What it does |
| --- | --- | --- |
| Move the board | H, or hold the space bar | Changes only one's own view |
| Pen | P | Draws. The app smooths the line |
| Line and arrow | L | A line. A second press on the tool switches to an arrow. Shift keeps it straight |
| Shapes | S | A rectangle. A second press switches to an ellipse. Never filled |
| Text | T | One line of up to 200 characters. A press on one's own text changes it |
| Eraser | E | Takes away whole strokes, one's own only |
| Pointer | O | A line that fades after 2 seconds, and is never stored |

- **The buttons for lines and shapes** show which of the two is chosen, a line or an arrow, a rectangle or an
  ellipse.
- **The eraser** also takes away what others drew for whoever opened the board, and for those who
  may delete messages. For everyone else, touching such a stroke shows "Mako drew this".
- **Undo** (Ctrl+Z) takes back one's own last stroke, also if others drew since. It works for as long as
  the board is open. It can bring back what the person erased.
- The keys work only while the board has the focus. The hotkey for talking always goes first.

![Choosing a color and a width](desktop-board-colors.png)

- Six colors and three widths. A screen reader reads "Yellow", "Medium". The choice stays on this
  device.

![The menu of a board](desktop-board-menu.png)

- **"Change the name", the picture and the grid** are there for whoever opened the board, and for those who may delete
  messages. So are "Clear" and "Close the board for everyone". Everyone else has only "Save as a picture".
- **"Save as a picture"** stores a PNG on this device, without names and pointers.
- Pressing the tile of the share makes that the large one. The board is then the small tile and
  stays open.

![An empty board, without the permission, reconnecting, too much, full, and the questions](desktop-board-states.png)

| State | What happens |
| --- | --- |
| Empty | One line of help, until the first stroke |
| Without the permission to write | The board without tools, and the reason |
| Reconnecting | Tools are off. After that the app loads the whole board, so that nothing is missing |
| Too much at once | Only that person's tools wait. Others notice nothing |
| Full | Nothing new is added. The eraser still works |
| The picture can't be loaded | The strokes on the empty board, and "The picture could not be loaded", with "Try again" |

- **Keeping:** "Keep" changes to "Kept", and later strokes are kept too. Everyone who may draw can do it.
  A kept board can be opened again in this channel, and goes on where it was.
- **A board that was not kept** is gone 10 minutes after the last person left the call, so that a lost
  connection doesn't end it. Then its strokes and its picture are deleted from the server.
- **Closing** ends it for everyone and asks only if it was not kept. Leaving the call closes
  nothing.

![The boards that were kept in a channel](desktop-board-kept.png)

- **Who sees them:** everyone who can see the channel, also outside the call. "Open" is there
  for people in the call who may write. A press on the picture shows a board large, without
  tools.
- **"More"** has "Save as a picture", and "Delete" for whoever opened it and those who may delete
  messages. It asks first.
- **Without a kept board** the tab is not there.

![Drawing, opening, the call, and kept boards on Android](android-board.png)

- **One finger draws, two fingers move and enlarge.** A pen draws while fingers move the board.
- **The board opens as its own page.** Like every page opened from a call, it has the call panel below, so that
  "Mute", "Deafen" and "Leave" stay in reach.
- **"Turn and fill the screen"** uses the phone sideways, with the tools in a row that can be hidden. "Mute", "Deafen",
  "Leave" and the state of the microphone stay in view at the side, and so does the line about who can read the
  board, also with the tools hidden. "Back" goes to the call and closes nothing.
- On Android "Keep" is in the menu of the board.
- A screen reader can't read a drawing. It reads the name, who draws, and every text on the board
  as a list.

| From | What |
| --- | --- |
| The server | The open board: name, who opened it, picture, grid, whether it is kept, and all strokes in one order for everyone |
| | New strokes live, also while they are drawn, and pointers that are never stored |
| | Who drew each stroke, and whether this person may draw, clear and close |
| | A refusal with its reason: too much at once, full, not allowed |
| | The kept boards of a channel, with a small picture that the app draws itself from the strokes |

## Dice and turns

For [#587](https://github.com/Sinoffate/null9/issues/587). The server part is in
[pull request 688](https://github.com/Sinoffate/null9/pull/688).

![Dice and the list of turns beside a call](desktop-dice.png)

- **"Dice and turns"** opens at the side, where threads and people stand too. The call, or a map, stays in view.
  A group that only wants dice leaves the turns empty.
- **Rolling:** type dice such as `2d6+3` or `1d20-1`, and press Enter. A press on "d6" adds one of
  them to what is typed. "Roll" stays filled in, so that the same roll is one press away.
- **What it is for** can be typed behind the dice, up to 50 characters: `2d6+3 climbing`.
- **A roll shows** who rolled, every die, what was added, and the sum in large numbers. Above 12
  dice, only the sum and "Show all 40" are there. The newest is at the top, and the panel holds the last 50.
- **The server rolls.** The app shows nothing as a result before the answer is there.

### When dice fall

- **With the panel closed,** the dice fall for a second at the bottom right of the call's page, with name and sum, and
  the result stays for 6 seconds. Several rolls stand above each other, three at most. It never covers a
  warning or a button.
- **With reduced motion** the result is there at once.
- **A short sound** comes from each app and never through the call. It can be turned off in the
  settings, with the other sounds.
- A screen reader reads "Tess rolled 14. 2d6+3: 5 and 6, plus 3".

### Turns

- **"Everyone here"** fills the list with the people in the call. "Add" takes a person or any name,
  such as "Cave troll". Up to 50 entries.
- **Who changes the list:** the game master. Without one, everyone in the call who may write.
- **While the game master is away** and still has the part, only whoever's turn it is can go on, with "Done". For
  anyone else's turn the call waits, or someone who may move members ends the part.
- **"Next"** goes to the next entry, and after the last one a new round starts. Whoever's turn it is has "Done",
  which does the same.
- **Changing the order** works by dragging, with Alt and the arrow keys, or by "Shuffle".
- **Someone who leaves the call** stays in the list, dimmed, and is not skipped by itself.
- **"More for turns"** has "Go back one", "Start again at round 1" and "Clear the list…".

### The game master

![The same panel for the game master, with a hidden roll](desktop-dice-master.png)

- **One person in a call can be it,** by pressing "Be the game master". Everyone reads who it is, so
  that nobody has hidden rolls in secret.
- **"Only I see it"** is there only for them. It stays on until they turn it off, and the roll has a
  dashed border and the words "Only you see this".
- **Others learn nothing of a hidden roll:** no sound, no line, no "rolled in secret".
- **Hidden rolls stay hidden** for good. The game master can say the number, or roll again openly.
- **It ends** with "Step down", or 5 minutes after they left the call. Then the hidden rolls are
  deleted. Someone who may move members can end it earlier.

![A map with tokens and dice that fall, when it is one's own turn](desktop-tokens.png)

- **One's own turn** turns the sign yellow, plays a short sound, and puts "It is your turn" with "Done" in the
  call panel, on every page. If Null9 is not in front, a notification comes. "Do not disturb" holds it
  back.
- **In the call panel,** where one question stands at a time, "It is your turn" comes after a ready check and
  before "Lower your hand?". The order is on the page of [pull request 663](https://github.com/Sinoffate/null9/pull/663).
- **On a locked phone** it says only "It is your turn", without names. "Done" asks to unlock the phone.

![Mistakes, empty lists, no game master, without the permission, and reconnecting](desktop-dice-states.png)

- **The number of dice and sides** in the message comes from the server: 100 dice with 2 to 1,000 sides.
- **When everyone has left the call,** the list and the rolls are deleted after 10 minutes, as a board
  is.

### Dice in a text channel

![Two people roll in a text channel](desktop-dice-chat.png)

- **`/roll 2d6+3`** sends a message with the result. It can be deleted, and never edited. There are no
  hidden rolls in a text channel.
- **A mistake** stands above the message box, and what was typed stays.
- An older app shows "Rolled 2d6+3: 14 (5, 6)".

![Rolling, turns for the game master, the own turn on another page, and tokens on Android](android-dice.png)

- On Android the panel is a page with the tabs "Dice" and "Turns". It opens on the one that was used last.
  For the game master, "Only I see it" stands above the dice, right over the button "Roll" and what is typed.

| From | What |
| --- | --- |
| The server | Every die of a roll, what was added, the sum, who rolled and what for, live. A refusal with its reason and its limit |
| | Hidden rolls to the game master's devices only, not even as an empty entry for others |
| | Who the game master is, and whether this person may roll, change the list and end the game master's part |
| | The list in its order, the round, and whose turn it is. A press on "Next" names the list it saw, so that two presses at once count once. If someone changed the list meanwhile, the app loads it again |
| | A message with a roll that nobody can edit, with a text for older apps |

### Tokens on a map

They get an issue once the whiteboard is built, and need nothing before that.

- **"Tokens"** is one more tool on a board with a grid. It puts people from the call, or any name, on a field, in
  the size of 1, 2 or 3 fields.
- **Moving:** each person their own token, the game master all of them. Without a game master, everyone
  who may draw moves any. The way and the number of fields show while it moves, and nothing limits it.
- **With the keyboard,** Tab goes from token to token, and the arrow keys move one by a field.
- A screen reader reads "Ann, column 7, row 5".

## Tournaments

For [#589](https://github.com/Sinoffate/null9/issues/589). The server part is in
[pull request 678](https://github.com/Sinoffate/null9/pull/678), and the app part in
[pull request 808](https://github.com/Sinoffate/null9/pull/808).

![The tournaments of a server, and the button Plan](desktop-tournament-plan.png)

- **The tab** shows the tournaments of all channels that the person can see. Those that run come first, with the
  person's own next match in yellow. Then the finished ones, with who won. The tabs stand below the title of the
  page. On a phone they are hidden while a tournament is open, because it has its own way back to the list.
- **"Plan"** replaces "Plan an event" and has one entry for each thing that the person may plan. With only one,
  it opens that window at once. A tournament needs only the permission to write in a channel.
- The tab is there once there is a tournament, or if the person may start one.

![Planning a tournament](desktop-tournament-make.png)

- **"The loser is out"** is the bracket, and "Everyone plays everyone" is the table. The app never says
  "knockout" or "round robin".
- **"Add"** takes people who can see the channel, or any name as a guest. "Everyone in Workshop" is there
  while the person is in a call. "Take the teams" stands there too, once a call is split.
- **With "Teams"** each entry has a name and up to 20 people, and "Add" makes a team.
- **The order counts in a bracket.** The app shuffles the list when it is filled at once, and "Shuffle" does it again.
  Dragging changes it, or Alt with the arrow keys. Below the list stands who skips the first round, with the right
  number.
- **"Start it"** is off below 2 entries, with the reason. The entries can't change afterwards.
- On Android it has two steps: first the name and the choices, then who plays.

### The bracket

![A bracket with seven people](desktop-tournament.png)

- **At the top** stands what the person can do now, with its button. For someone without a match, it
  is "Next: Orrin against Dax", or "Vee won" at the end. Whoever runs it has "Enter the result" for that next
  match too.
- **A yellow border** means that a match can be played now. A tick, bold letters and the score show who won, so
  that no color is needed.
- **Names of rounds,** from the end: "Final", "Semifinals", "Quarterfinals", then "Round of 16" and "First
  round".
- **With 32** the bracket is larger than the window. It opens at the person's own match, or at the
  next one, and moves by dragging and scrolling. The names of the rounds stay at the top.
- **A press on a match** opens it, also on a name in it. For those who can't enter its result, the window shows
  who is in each team.
- **"More"** has "Take me out", and for whoever runs it "Players can enter results" and "Delete the
  tournament…". Deleting asks first.
- **Taking oneself out** asks first and says what happens: "Your matches and results stay, without your
  name." Whoever runs it then lets the other side win.

### Results

![Entering a result](desktop-tournament-result.png)

- **Who won is one press.** The score can stay empty. Once both scores are typed, the app chooses the
  higher one as the winner, and that can be changed, because in some games the lower one wins.
- **"A draw"** is a third choice, only in a table.
- **Who can enter it:** whoever runs the tournament, and the two sides if that is allowed.

![The message, notifications, mistakes, corrections, teams, and empty pages](desktop-tournament-states.png)

- **Correcting** is for whoever runs it. The window says what changes in the next match.
- **Too late:** once the next match has a result, the window names that match.
- **Two results at once:** the second person reads what the first one entered.
- **"You play Vee now"** comes once for each match, when both sides are known. "Show" opens the
  bracket. In a table, where many matches can be played at any time, it comes only for the first one. In the app
  it stands above the page, so that it never covers the buttons of a call, and goes after 30 seconds.
- **On a locked phone** it says only "News about a tournament", without names, unless the person turned on "Show
  names on the lock screen".
- **In [streamer mode](main-screens.md#streamer-mode)** both this and "It is your turn" are held back as
  notifications. The sign in the call, the call panel and the bracket still show them.
- **The message in the channel** changes with the tournament later on. At first it is a plain message,
  "Rocket League cup has started. It is in Events, under Tournaments.", and older apps show that too. It has no
  link, because the app opens no links to its own pages yet.

### Everyone plays everyone

![A table with what is next and what was played](desktop-tournament-table.png)

- **The order** follows wins, then draws. People with the same numbers share a place, and the app decides
  nothing between them.
- **"Next"** has all matches that can be played now, with one's own first.
- In a narrow window the matches stand below the table.

![A bracket by rounds, who plays, a result, and a table on Android](android-tournament.png)

- **On Android a bracket shows one round at a time,** and opens at the one that is being played. Below each match
  stands where the winner goes. Swiping sideways changes the round.
- A screen reader reads "Semifinal 1 of 2. Ann against Vee. Can be played now", on every device, round by round.

| From | What |
| --- | --- |
| The server, there already | One tournament with its entries, matches and results, live, and who may do what |
| | A refusal when the result has changed since, or the next match has one |
| | One list for all channels of a server that the person can see, with who won, how many matches were played, and the person's own next match |
| Later | A message in the channel that follows the tournament. Until then the app posts a plain message when one starts |
| | The notification for a match on phones that only have the quiet connection. Reminders for [events](https://github.com/Sinoffate/null9/issues/552) need the same, so it is built once for both |

## In the other interfaces

They need nothing new to look at. "Activities" brings the board and the dice, and the page "Events" opens in the
normal view. The board opens as a shared screen does there. Whose turn it is stands where an interface
shows the state of the call. The command line gets `/board`, `/roll 2d6+3`, `/turns`, `/next` and
`/tournaments`. `/roll` in a call rolls for the call.

## Beyond the plan

These points came up while drawing. `planner` agreed on 2026-12-30, and the plan says the same.

1. **The eraser takes away one's own strokes only,** as undo does. Otherwise anyone could clear a
   board without the permission for it.
2. **A board that nobody keeps is deleted** 10 minutes after the call is empty. The server then holds as
   little as possible.
3. **A hidden roll leaves no trace for others.** They can ask the game master instead.
4. **The game master is only a part someone takes for the evening,** without a permission of its own.
   Everyone sees who it is.
5. **Anyone who may write in a channel can start a tournament,** as the server part has it. Events need a
   permission of their own.
