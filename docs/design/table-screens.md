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
| Boards that were kept | "Kept here" at the top of the voice channel, tab "Boards" | The same |

On an older server, none of these are there.

## Whiteboard

For [#585](https://github.com/Sinoffate/null9/issues/585). `security-engineer` has not yet agreed that
the server stores boards, so that part can change.

![Opening a whiteboard](desktop-board-start.png)

- **Only the name is asked,** and it is filled in: "Board", or the name of the picture. "Open" is one
  press away with an empty board.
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

- **The eraser** also takes away what others drew for whoever opened the board, and for those who
  may delete messages. For everyone else, touching such a stroke shows "Mako drew this".
- **Undo** (Ctrl+Z) takes back one's own last stroke, also if others drew since. It works for as long as
  the board is open. It can bring back what the person erased.
- The keys work only while the board has the focus. The hotkey for talking always goes first.

![Choosing a color and a width](desktop-board-colors.png)

- Eight colors and three widths. A screen reader reads "Yellow", "Medium". The choice stays on this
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
- **The board opens as its own page,** with the call panel below, so that "Mute" stays in reach.
  "Turn and fill the screen" uses the phone sideways, with the tools in a row that can be hidden. "Back" goes
  to the call and closes nothing.
- "Keep" is in the menu there.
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

For [#587](https://github.com/Sinoffate/null9/issues/587).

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

![Mistakes, empty lists, no game master, without the permission, and reconnecting](desktop-dice-states.png)

- **The number of dice and sides** in the message comes from the server, so the drawing's 100 is only an example.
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

| From | What |
| --- | --- |
| The server | Every die of a roll, what was added, the sum, who rolled and what for, live. A refusal with its reason and its limit |
| | Hidden rolls to the game master's devices only, not even as an empty entry for others |
| | Who the game master is, and whether this person may roll, change the list and end the game master's part |
| | The list in its order, the round, and whose turn it is. A press on "Next" names the turn it saw, so that two presses at once count once |
| | A message with a roll that nobody can edit, with a text for older apps |

### Tokens on a map

They get an issue once the whiteboard is built, and need nothing before that.

- **"Tokens"** is one more tool on a board with a grid. It puts people from the call, or any name, on a field, in
  the size of 1, 2 or 3 fields.
- **Moving:** each person their own token, the game master all of them. Without a game master, everyone
  who may draw moves any. The way and the number of fields show while it moves, and nothing limits it.
- **With the keyboard,** Tab goes from token to token, and the arrow keys move one by a field.
- A screen reader reads "Ann, column 7, row 5".

## Beyond the plan

These points came up while drawing. `planner` has not agreed yet.

1. **The eraser takes away one's own strokes only,** as undo does. Otherwise anyone could clear a
   board without the permission for it.
2. **A board that nobody keeps is deleted** 10 minutes after the call is empty. The server then holds as
   little as possible.
3. **A hidden roll leaves no trace for others.** They can ask the game master instead.
4. **The game master is only a part someone takes for the evening,** without a permission of its own.
   Everyone sees who it is.
