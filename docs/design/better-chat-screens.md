# Screens for better chats

**Status:** Proposals for [#961](https://github.com/Sinoffate/null9/issues/961). The project owner agreed to [the
features](../plans/newcomers-and-stepping-in.md) on 2027-01-01 and has not seen the screens yet. The plan counts for what happens behind
them. What the screens added is listed under [beyond the plan](#beyond-the-plan).

| Feature | Issue |
| --- | --- |
| [Short commands](#short-commands) | [#963](https://github.com/Sinoffate/null9/issues/963) |
| [Tables](#tables) | [#965](https://github.com/Sinoffate/null9/issues/965) |
| [Unread and for later](#unread-and-for-later) | [#967](https://github.com/Sinoffate/null9/issues/967) |
| [A new version of a file](#a-new-version-of-a-file) | [#968](https://github.com/Sinoffate/null9/issues/968) |
| [Suggestion box](#suggestion-box) | [#969](https://github.com/Sinoffate/null9/issues/969) |
| [Who can help](#who-can-help) | [#966](https://github.com/Sinoffate/null9/issues/966) |
| [What it said before](#what-it-said-before) | [#984](https://github.com/Sinoffate/null9/issues/984) |

The rules from [main screens](main-screens.md) hold here too. Names and numbers in the pictures are examples. All of it is behind the switch for what comes after 0.5.0
until that is out.

## Where to find them

The places follow [the map of the app](where-things-go.md).

| What | Where | Second way |
| --- | --- | --- |
| Short commands | The page "Short commands" under "You" in the Null9 settings | `/` at the start of a message. "Save as a short command" in the group "Keep" of your own message |
| A table | A paste into the message box | Lines with bars |
| Mark as unread | The menu of a message | |
| Keep for later | The group "Keep" in that menu. The list is the tab "For later" in "Catch up" | |
| New version, all versions | The menu of a file | A file dropped on the message. "Version 3" below the name |
| Suggestion box | The settings of a text channel | |
| What you can help with | "Profile" in the Null9 settings | |
| Who can help | The tab "Can help" on "People" | `/whoknows` |
| What it said before | "edited" at the message | "What it said before" in the menu of the message, if it has earlier texts |
| Keeping earlier texts | "Rules for messages" in the settings of a server | |

## Short commands

![Your own short commands](desktop-short-commands.png)

- **Each line** has the word, the start of the text, "Change" and "Delete". The list is sorted by word.
- **The line with the lock** is always there, and can't be closed. On a device that doesn't share its settings it says "They are on this device only. Keep no
  passwords here."
- **From a private message** nothing can be saved as a short command, because the host could read it then.
- **The mark "Needs a new word"** comes when Null9 took the word. A press on it opens the window with the cursor in the word.

![A slash in the message box](desktop-short-commands-box.png)

- **The list opens** only when `/` is the very first character. It works like the lists for "@" and ":": the arrow keys choose, Enter or Tab takes one, Escape closes it.
- **Null9's own commands** stand first, where the message box has any. Yours come below them.
- **What was typed after the word** stays behind the text that is put in. If there is text in the box already, only the word is replaced.

![Short commands in all their states](desktop-short-commands-states.png)

- **"Put the cursor here"** sets the one mark, where the cursor stands. Without a mark, the cursor goes to the end.
- **The count** stands beside the button. At 50 the button is dimmed, with the reason below it.
- **A slash that fits nothing** is sent as it was typed, as today.

## Tables

![A table in a channel](desktop-table.png)

- **Numbers** stand at the right, and words at the left. A column is for numbers when each of its cells is one or is empty.
- **The line below** is there only while the table is sorted or the pointer or the keyboard is on it. "Copy as a table" is in the menu of the message too.

![A pasted table at the message box](desktop-table-paste.png)

- **The table stands above the box,** as a file does, so that one can still write a sentence. The cross takes it out.
- **"Keep it as text"** puts it into the box as it was copied. "Make it a table" goes back, until something else is typed.
- **Only what the clipboard calls a table** becomes one, or at least two lines that have the same number of tabs. Code with a tab in it stays text, and a paste into a code block too.

![Tables in all their states](desktop-table-states.png)

- **A wide table** scrolls with Shift and the wheel, with the arrow keys once it has the focus, and by swiping.
- **More than 12 columns or 50 rows** becomes a file, and the line says so before it is sent.
- **The first line** is always the heading, also if a paste has none. Nothing is guessed.

## Unread and for later

![Messages kept for later](desktop-for-later.png)

- **The newest kept one is at the top.** A press on a line leads to the message, and it stays on the list until "Done".
- **The tray** doesn't count them. Its yellow number is for what others want from this person.
- **No reminder and no number** pushes anyone to empty the list.

![Unread and for later in all their states](desktop-for-later-states.png)

- **"Mark as unread"** is in the menu itself, because it is needed often. "Keep for later" is in the group "Keep", and says "Take off the list" once it is kept.
- **The channel stays open** after "Mark as unread", and isn't read again by itself before one leaves it and comes back. Otherwise it would be read at once.
- **If an earlier message is unread already,** the line "New" stays there, and the app says "Already unread from further up.", without "Undo".
- **In a thread** that the person doesn't follow, marking a reply makes them follow it.
- **Mentions** before that message don't come back. The number in yellow counts only those after it.
- **From a private message,** the entry has "Only on this device". The same list on another device doesn't say that something is missing.

## A new version of a file

![A file that got two new versions](desktop-file-new-version.png)

- **The line in the channel** is small and muted, and counts as unread like a message, without a sound. A press leads to the message with the file.
- **"Version 3"** is there from the second version on.

![The versions of a file](desktop-file-versions.png)

- **"Open"** does what it does for any file: pictures and text show in Null9, everything else is saved first.

![Versions of a file in all their states](desktop-file-versions-states.png)

- **It asks each time,** with the sentence that everyone can still open the older ones. So nobody puts in a version to hide a mistake.
- **The same name in the message box** brings the question for a file that one sent in this channel in the last 7 days. "Send it as a new file" is as easy to reach.
- **The newest** can't be deleted alone. Otherwise an older one would come back without a word.
- **While it is sent,** the message keeps the version from before, with the progress below the name.

## Suggestion box

![A channel as a suggestion box](desktop-suggestions.png)

- **The button for votes** has an arrow up, the number, and a thick edge once one voted. It is read out as "I want this too, 9".
- **The order stays** while one looks. Votes that come in change the number, and the list is sorted again when one comes back or presses "Most wanted".
- **"Done and not planned"** is closed at first. "Planned" ones stay above, with the others.
- **"Suggest something"** takes the place of the message box, because nobody chats here. Talking is in the thread, behind "3 replies".

![The suggestion box in all its states](desktop-suggestions-states.png)

- **Whoever may read may vote,** as with [polls](../server-api.md#polls). Who may write may suggest.
- **"What becomes of it?"** is in the menu of a suggestion, for people who may delete messages of others. The line with the reason can stay empty.
- **Turning the box off** makes ordinary messages of them. The votes stay on the server and are there again with the box, and the question before says so.

## Who can help

![The tab "Can help"](desktop-can-help.png)

- **The search finds** names and words in both tabs. What fits is marked by an edge and by bold type.
- **Who is there** comes first, then "Away", then "Do not disturb", then the others. Within that, by name. Nobody is above others for how much they help.
- **A press** opens the profile, as elsewhere on "People".

![Asking from the message box](desktop-who-knows.png)

- **Nobody is chosen at first.** The picture is from after a press on Tess. So nobody calls five people by pressing Enter twice.
- **"Put 1 name in the message"** replaces the command with the names, and the cursor stands behind them.

![Who can help in all its states](desktop-can-help-states.png)

- **"Not now"** is on the same page as the words, for each server on its own.
- **The list of what others wrote** comes after two letters, with how many people wrote it.
- **For moderators,** "Take it off" is in the menu of an entry in the profile.

## What it said before

![What a message said before](desktop-earlier-texts.png)

- **The newest first.** Each text is marked with what changed since the one before it. Green with a line below came in, and red with a line through it went away.
- **If an earlier text was taken out,** the one after it has no marks at all. Otherwise the words that went away could still be read there.
  This also holds for "Now". The server leaves a taken out text at its place with `removed`.
- **"At first"** stands only at a text whose time is the one at which the message was sent. After more than 20 changes, or a change within the first minute, the oldest
  one says "Before" like the others. The oldest never has marks.

![Earlier texts in all their states](desktop-earlier-texts-states.png)

- **"Others can see what it said before"** comes with the first change, above the message box. It waits for "Got it" before anything is sent, and Escape leaves the message as it was.
- **"edited" is a button** only if the message has `has_earlier_texts`. Otherwise it is the word that it is today. So nobody learns from it how many changes there were.
- **"Take out"** asks, because it can't be brought back.
- **Turning it off** for the server asks too, with the red button. Turning it on needs no question.
- **If the message goes** while the window is open, its texts go from the window at once.

## On Android

![A slash, tables, for later and the versions of a file on Android](android-chats.png)

![The suggestion box, who can help, earlier texts and short commands on Android](android-chats-more.png)

- **Everything to press is 48 high.** The menu of a message comes with a long press, and "Keep" opens in the same sheet.
- **The first column of a table** stays while the others move under it. If it is wider than a third of the screen, its words wrap.
- **"Done"** is a tick, with the word for screen readers. Swiping a line away does the same.
- **"New version…"** opens the phone's own choice of files.
- **The list for `/`** shows at most four lines, and scrolls. It ends above the keyboard.

## During a call

The call panel stays below all of these. None of them opens by itself. In streamer mode, the page "Short commands" and the tab "For later" stay
hidden until a press on "Show", because they are not meant for viewers. The list for `/` shows only the words.

## Keyboard and screen reader

- **Tables** are real tables, with the heading read for each cell. A heading is a button, and says "sorted, highest first".
- **Menus** have every action that a pointer can do. Dropping a file is never the only way.
- **The list for `/`** keeps the focus in the message box, and reads the chosen line with the start of its text.
- **Votes** are switches: "I want this too, 9, pressed". The new number is read after a press.
- **Came in and went away** are read as "came in: Sunday" and "went away: Saturday", and not only colored.
- **The lines with "Undo"** take no focus. Ctrl+Z does the same while they are there and no text is being written.
- **Signs and words** carry the meaning, never color alone.

## What they need

| Feature | From the server |
| --- | --- |
| Short commands | Nothing new. They go with the [settings on all devices](../security-model.md#settings-on-all-devices) |
| Tables | Nothing |
| Unread and for later | A way to set the place that one has read back to an earlier message, and the list with a limit |
| Versions | The list of versions of a file, and the line in the channel as a message of its own kind |
| Suggestion box | The switch of a channel, a title, votes, and what became of it with its reason |
| Who can help | The words for each server, "Not now", and how often others wrote the same |
| What it said before | The list of texts, `has_earlier_texts` and the switch of the server |

Without the field that says the server has a feature, its entry is missing, as the map says.

## In the other interfaces

The message box, the menu of a message, tables and files come from the same parts in every interface. "For later", "Can help", "Short commands" and the earlier texts open in the
normal view. A suggestion box opens there too. An interface that shows channels in its own way shows its suggestions as ordinary messages.

## Beyond the plan

1. **Short commands** keep what was typed after the word, and show how many there are.
2. **Pasting:** what counts as a table, and that its first line is always the heading.
3. **Unread** lasts until one leaves the channel and comes back.
4. **The tray** doesn't count what is kept for later.
5. **The same file name** brings a question within 7 days.
6. **The suggestion box** has "Suggest something" in place of the message box, and keeps its votes while it is off.
7. **Nobody is chosen at first** after `/whoknows`.
8. **No marks after a text that was taken out.**
9. **Streamer mode** covers the short commands and the list for later.
