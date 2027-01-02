# Screens for stickers

**Status:** Proposals for [#1104](https://github.com/Sinoffate/null9/issues/1104). The project owner agreed to the feature on 2027-01-01
and has not seen the screens yet. What the screens added to the plan is listed under [beyond the plan](#beyond-the-plan). They are for
[#1113](https://github.com/Sinoffate/null9/issues/1113).

The rules from [main screens](main-screens.md) hold here too. Names and pictures are examples. Stickers are behind the switch for what comes after
0.5.0. The other screens of the same plan are [finding help and telling us what went wrong](help-and-reports-screens.md).

## Where to find them

The places follow [the map of the app](where-things-go.md).

| What | Where | Who |
| --- | --- | --- |
| Sending one | The third tab, "Stickers", in the window of the emoji button | Whoever may write there |
| Making one from a picture | "Make a sticker" in the group "Keep" in the menu of a message with a picture | Whoever may add emoji and GIFs |
| Making one from a file | The plus beside the search in that tab, and the settings | The same |
| Looking after them | "Emoji, GIFs and stickers" in the settings of the server, its third tab | The same |

On a server without stickers, or with the switch off, the tab and the entry are missing. The page in the settings is called "Emoji and GIFs" then, as today.

## Sending one

![Stickers in a channel, and the window to send one](desktop-stickers.png)

- **Two presses.** The window opens on the tab that was used last, with "Used last" at the top. The press on a sticker sends it, and the line at the bottom
  says so.
- **In the chat** a sticker stands without a frame and without a file name. It is about four lines of text high, grows with the size of the text, and is
  never larger than 160 pixels.
- **Its name** shows when the mouse rests on it.
- **Reactions, answers and the menu** work as with every message.

## Making one

![Making a sticker from a picture](desktop-sticker-make.png)

- **Three shapes:** as it is, round, or cut by hand. The line for cutting closes by itself when it comes back to its start.
  Pulling draws, and pulling with Shift moves the picture.
- **"White outline"** is on at first, so that a dark sticker can be seen on a dark theme.
- **"A few words on it"** has room for 20 letters. They stand at the bottom, and can be left empty.
- **The name is required.** "Make it" says so when it is missing. What someone writes on the sticker is offered as its name.
- **"In the chat"** shows it in its real size.
- **Who posted the picture** is named, before it is made. The line is missing for one's own picture.
- **Only the cut part** goes to the server as the sticker. Place and camera details are removed.

![Stickers in all their states](desktop-sticker-states.png)

- **Whoever posted the picture** gets a notification with "Take it back". "Fine" only closes it.
- **"It shows me. Take it off"** takes it out for everyone at once, without a question and without asking who it was. Whoever made it, and whoever looks
  after stickers, sees in the log that it was taken off, without a name of the person who did it. There are 20 a day for each person, as on the photo wall.
- **In private messages** there is no "Make a sticker". It would put a picture that only two people can see on the server for all.
- **A sticker in a private message** is sealed like a picture. The other person can't press "Send it too" if they aren't on that server.
- **With "Load pictures" turned off,** the tab shows names, and they can be sent like that.

## Looking after them

![The stickers of a server in its settings](desktop-sticker-settings.png)

- **The pencil** changes the name. The picture itself can't be changed afterwards, because old messages would change with it.
- **The newest** stand first.

## On Android

![Sending, cutting, naming, and a press on a sticker](android-stickers.png)

- **The maker has two pages,** because the line needs the room: first the shape, then the words and the name.
- **One finger** draws the line, and two fingers move and zoom the picture.
- **A long press** on a sticker in the sheet shows it large, with its name. A short press sends it.

## Keyboard and screen reader

- **The tab** is a grid. The arrow keys move in it, Enter sends, and the name is read: "Nope, sticker". Typing goes into the search.
- **In a chat** a sticker is read as "Sticker: Nope". Its words are not read on top of that, so the maker suggests them as the name.
- **Cutting** works with the keyboard: the arrow keys move the point, with Shift in larger steps. Enter sets a corner, and Backspace takes the last
  one back. "As it is" and "Round" need no cutting at all.
- **The focus starts** on the shape. Escape closes the window, and asks first if something was cut.
- **Moving stickers** stand still for people who turned movement off, and while another app is in front. The button to let one move can be reached with the keyboard.

## In the other interfaces

Every interface shows a sticker where it shows pictures, and its name where it shows only text. The window of the emoji button is the shared one.

## Beyond the plan

1. **No "Make a sticker" in private messages.**
2. **The name is required,** and is suggested from the words.
3. **The white outline** is on at first.
4. **Undo for 10 seconds** after "It shows me. Take it off", and 20 a day.
5. **Only the name** of a sticker can be changed later.
6. **With a started answer,** a press adds the sticker to it, and "Send" sends both.
7. **A name can be there once** on a server.
