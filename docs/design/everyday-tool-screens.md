# Screens for everyday tools

**Status:** Proposals for [#836](https://github.com/Sinoffate/null9/issues/836), which come after release
0.5.0. The project owner agreed to [what each feature does](https://github.com/Sinoffate/null9/pull/815) on
2026-12-31. The screens are our choices, and what they added is listed under
[beyond the plan](#beyond-the-plan).

The rules from [main screens](main-screens.md) and [tasks and newcomers](tasks-and-newcomers-screens.md) hold here
too. Names, addresses, sizes and times in the pictures are examples.

## Rules for these screens

- **Nobody learns more than they may see.** A link to a line, a decision or a search result never names a channel or
  file that is hidden from whoever looks.
- **What a person typed or marked is kept** when it could not be saved or sent, and the button is "Try again".
- **An entry that the person may not use is not there.** Only where they would look for it, a line says who may.
- **On an older server,** a button for something it can't do is not there.
- **During a call** on a phone, all of these pages leave mute, deafen and leave in view, as [the map of the
  app](where-things-go.md) asks for every page.

## Where to find them

The places are in [the map of the app](where-things-go.md), which this page extends.

| What | On a computer and on Android |
| --- | --- |
| [Long pastes](#long-pastes) | By themselves, when pasting into the message box |
| [Decisions](#decisions) | "Keep" in the menu of a message, and the tab "Decisions" in "Kept here" |
| [Find a time](#find-a-time) | "Find a time or a game" in the plus, and in "Plan" on the page of events |
| [Forms](#forms) | "Fill in the form" above the message box. Made in the channel settings |
| [Saving a channel](#saving-a-channel) | "Save a copy" in the channel settings |
| [Words in a picture](#words-in-a-picture) | On a picture before it is sent, and in the search |
| [The check before an update](#the-check-before-an-update) | "Updates" in the settings of the server, under "This machine" |

## Long pastes

For [#838](https://github.com/Sinoffate/null9/issues/838).

![A long paste as a file at the message box](desktop-paste.png)

- **The name can be typed over at once.** It is selected up to its ending. Null9 suggests `paste.txt`, or an ending that fits.
- **"Keep it as text"** is there only if the paste fits into a message, which holds 8,000 characters.
- **Only the pasted part** becomes a file. What was typed before stays in the box.

![A long file in a channel, with its first lines](desktop-paste-preview.png)

- **The first 10 lines** have numbers and don't wrap. Copy and save are icons with a tooltip.
- **Every text file** looks like this, however it was sent.

![All of it, with a search and a line that was linked](desktop-paste-open.png)

- **A press on a number** copies a link to that line, and marks it. The line at the bottom says so.
- **"2 of 3"** and the arrows lead through what the search found. Enter goes on, Shift with Enter goes back.
- **Long lines** scroll sideways. "Break long lines" wraps them, and the numbers stay with the first part.

![Long text files in all their states](desktop-paste-states.png)

- **A paste that is too long and may not be a file** stays in the box, with how many characters are too many. "Send" waits until it fits.
- **Signs that hide or turn text** show as a mark with their number and what they do. "Copy" copies the text without
  the marks. It also leaves out the signs that turn text and those that a terminal acts on, so that pasting it presses no keys.
- **A link to a line** reads the same for a hidden channel and a deleted message.

![The paste, the file, all of it and one line on Android](android-paste.png)

- **On Android** a press on a number opens a sheet, because there is no pointer to hover with.

**Keyboard and screen reader:** pasting says "Your paste is long, so it goes as a file. 48 lines. Keep it as text". In the open file the
arrow keys go from line to line, and a screen reader says "line 1,204, audio paused for 1,400 ms". Ctrl+F goes to its search, Ctrl+G to
a line by its number, and Escape closes.

| From | What |
| --- | --- |
| The app | The file, the first lines and the search, on the device |
| The server | Nothing new. It gets an ordinary file |

## Decisions

For [#839](https://github.com/Sinoffate/null9/issues/839) and [#840](https://github.com/Sinoffate/null9/issues/840).

![Marking a message as decided](desktop-decided-mark.png)

- **"What was decided"** may stay empty. Then the words of the message stand in the list.
- **"This replaces"** says "Nothing" at first, and offers the decisions of this channel that still stand.

![The decisions of a channel, beside it](desktop-decided.png)

- **The sign below the message** is a word with an icon, in muted color. A press opens the list at this decision.
- **A press on a decision** goes to its message, with the talk before it.
- **One that was replaced** stays in its place by date, crossed out, with a link to the new one. Screen readers hear "replaced".

![Decisions in all their states](desktop-decided-states.png)

- **"More"** comes when a channel has more than five tabs. Pins, files, tasks and decisions stay in view.
- **When a message is deleted,** the list shows none of its words. An own line that repeats them goes too.
- **A line without its message** can't be changed any more, only taken off, because the server changes a decision through its
  message. The picture says that whoever marked it can type a new one. That is not built.
- **When someone else marked it first,** the app says who and how, with "Show it" and "Close". There is no "Use my line", because
  nobody changes what someone else wrote.
- **Taking a mark off** asks once. If it had replaced an older decision, that one stands again.

![The menu, marking, the sign and the list on Android](android-decided.png)

**Keyboard and screen reader:** Tab goes to the list, the arrow keys move in it, Enter goes to the message. A screen reader says "We raid on
Fridays, at 21:00, decided, marked by Ann today, 1 of 4".

| From | What |
| --- | --- |
| The server | The decisions of a channel in pages, with line, writer, day, message and what replaced them |
| | News when one is marked, changed or taken off, only for people who see the channel |
| | Whether the words of the message are gone |
| | A refusal with the decision that is there, when someone else marked the message first |

## Find a time

For [#841](https://github.com/Sinoffate/null9/issues/841) and [#842](https://github.com/Sinoffate/null9/issues/842).

![Asking when people are free](desktop-free-ask.png)

- **One window has both questions.** "When are you free?" is for a group that knows no time yet. "Vote on games and times" is
  the [game night vote](game-night-screens.md#game-night-vote). The app remembers which one the person used last.
- **Without the permission to plan events** there are no tabs, and the entry is "Find a time".
- **Up to 14 days,** picked one by one or by dragging. They don't have to follow each other.

![The question in the channel](desktop-free-card.png)

![Marking when one is free](desktop-free-mark.png)

- **First what to mark, then drag.** "Free" is chosen at first. A press on the name of a day or an hour marks the whole row or column.
- **Each kind has its own look:** a tick, stripes, or empty. Color never says it alone.
- **"Not free" is what stands there at first,** and counts only after "Save". Until then the person is among those who haven't
  answered. "I can't on any day" saves that in one press.
- **Who sees it** stands beside the grid before the first answer, and on the message.

![When everyone is free, and who](desktop-free-result.png)

- **Each half hour has a number.** "+1" is someone who can if need be. Brighter means more people are free.
- **"Suits most"** has up to three times, by how many are free, then by how many can if need be, then by how long. A press marks it in the
  grid. Dragging marks any other.
- **Who can** is listed for the marked time, and who hasn't answered. The page never lists who can't.
- **"Copy the time"** puts it into a message, where [everyone reads it in their own zone](daily-screens.md#times).

![Planning the event from it](desktop-free-plan.png)

- **"Plan it"** opens [the window for an event](game-night-screens.md#events) with all of it filled in. Everyone who marked the whole time as free
  is put down as coming, and can say no. Someone who can if need be is asked.
- **Only people who can see the voice channel** are put down. If somebody can't, the window says how many, as it does for a vote.

![Finding a time in all its states](desktop-free-states.png)

- **In another time zone** the hours may go past midnight. The date of the next day then stands in the column.
- **When the clocks change,** the hour that is missing isn't there, and one that comes twice stands twice.
- **The list** comes by itself when a screen reader runs, and from "Show as a list" in the menu of the message.

![Asking, marking, the result and the event on Android](android-free.png)

- **On Android** the days stand below each other, and a press marks half an hour. Nothing has to be dragged.

**In the app** a few things differ from the pictures. "From" and "To" are lists of half hours, because the server takes no
others. The window for the event has its end filled in too. "Tell people in" starts at "Nobody", because the card in the
channel already shows the event. On a phone the buttons at the bottom stand below each other, as in every window over a call.
"Delete your times", in the menu of the message, takes one's answer back. Until the [game night
vote](game-night-screens.md#game-night-vote) is built, there are no tabs and the entry is "Find a time" for everyone.

**Colors:** the numbers have at least 4.5:1 on each step of blue. A light theme goes from light to dark instead.

**Keyboard and screen reader:** the arrow keys move in the grid, Space marks, and Shift with the arrow keys marks several. A screen
reader gets the list of days and hours, with three choices each. In the result it says "Friday, 8 January, 20:00, 5 free, 1 if need be".

| From | What |
| --- | --- |
| The server | A message with the title, the days and hours as moments, and whether it became an event |
| | The answers of each person, live, for people who see the channel, and who hasn't answered yet |
| | Saving one's own answer whole, so that two devices lose nothing |
| | Deleting the answers a week after the last day |
| The app | Sums, the best times and the time zones, on the device |

## Forms

For [#843](https://github.com/Sinoffate/null9/issues/843) and [#844](https://github.com/Sinoffate/null9/issues/844).

![A filled in form as a message, and the button above the message box](desktop-form.png)

- **The message** has the first field as its heading, and the others in order below their names. An empty field is left out.
- **"Fill in the form"** shares its line with "Slow mode" and with who is typing, so that never two lines stand above the box.

![Filling in a form](desktop-form-fill.png)

- **What has to be filled in** says so in words, not with a star.
- **Closing keeps it** on this device. The button is then "Go on with the form".
- **The hint** stands in the empty field, and a screen reader reads it with the name.

![Making a form](desktop-form-make.png)

- **One field is open at a time.** Dragging changes the order. With the keyboard, Alt and an arrow key do.
- **"Show how it looks"** opens the form as others see it, and sends nothing.

![Forms in all their states](desktop-form-states.png)

- **Not built yet:** who changed a form and when, because the server only writes that into the log, and the note about
  webhooks, because there are none.
- **"Only with the form"** puts one button where the message box was. Threads keep their box. The switch can't be on without a form.
- **Someone who may not attach files** can leave a field for a file empty, even one that has to be filled in.
- **A form that changed** while someone filled it in keeps every field that is still there. The words of one that is gone
  stand below the form, to copy.

![Only with the form, filling it in, the channel settings and making one on Android](android-form.png)

**Keyboard and screen reader:** the window is a form with real labels. After "Send" with something missing, the focus goes to the first such field and its
words are read. The message is read as a list of names and answers.

| From | What |
| --- | --- |
| The server | The forms of a channel, with their order, fields, hints and choices, and a number that grows with each change |
| | A message made from a form, with the names that the fields had then |
| | A refusal that names each field that is wrong |
| | Whether the channel takes only the form, and how many webhooks and bots post there |

## Saving a channel

For [#845](https://github.com/Sinoffate/null9/issues/845).

![What the app says before it saves](desktop-save-channel.png)

- **How much it is** changes with the time span and the size of files.
- **Three things are said before,** in plain words: the channel is told, what is deleted later stays, and the folder is not locked.
- **The button says both:** "Tell the channel and save".

![While it saves, and the line in the channel](desktop-save-running.png)

- **It goes on** when the window is closed. The row in the channel settings has the state, and nothing is added to the main window.
- **"Stop"** keeps what is there. "Go on" picks it up again within a day, with what the channel had when it began. So it tells the channel only once. Later it is a new copy, and the channel is told again.

![The first page of the saved copy, in a browser](desktop-saved-start.png)

- **The first page** says what it is, who made it and when, in which time zone, and what is left out.
- **The pages** follow the light or dark setting of the system. They need no script, no font and nothing from the internet.

![A month of the saved copy, with a dark system](desktop-saved-month.png)

- **A link** always has its address beside it. A file that Null9 doesn't know by its content has `.saved` at its end.
- **A spoiler** opens with a press, by HTML alone. The search of a browser may open one too. [#845](https://github.com/Sinoffate/null9/issues/845) looks at that in its trial.
- **Names** are as they were on that day. Pictures of people are left out.

![Saving a channel in all its states](desktop-save-states.png)

- **The line comes first.** If the channel can't be told, nothing is saved.
- **The permission** says that it is a promise of the app and not a lock.

![The channel settings, before, while it saves and the line on Android](android-save.png)

**Keyboard and screen reader:** how far it is gets announced at each quarter, not at each percent. The saved pages have headings for each day, so that a
screen reader can go from day to day.

| From | What |
| --- | --- |
| The server | How many messages and files, and their size, for a time span |
| | A permission, and one step that writes the line in the channel and the log, before anything is read |
| The app | The pages, the folder and going on after a stop |

## Words in a picture

They wait for the trial in [#846](https://github.com/Sinoffate/null9/issues/846). If neither library reads well enough, these screens are not built.

![The words in a picture, before it is sent](desktop-picture-words.png)

- **"Words, 16"** stands beside "Mark up" once the device has read the picture. It opens nothing by itself.
- **"Take the words out"** removes all of them for this picture. "Put the words back" undoes it. The picture itself doesn't change.

![A search that finds them](desktop-picture-found.png)

- **"Found in a picture"** stands below the picture itself, never the words alone, because a device can misread them.
- **The frame** around the place is left out if the library doesn't give one.

![Words in pictures in all their states](desktop-picture-states.png)

- **"Send" never waits.** If the device is still reading, up to 3 seconds pass in the background, and then the picture goes without words.
- **Afterwards** the menu of the picture has the words. The person who sent it can still take them out there.
- **A spoiler** is found and stays covered.

![A picture before sending, its words, a search and the setting on Android](android-picture-words.png)

**Keyboard and screen reader:** "Words in this picture" is announced once with their number. On a sent picture a screen reader says "Picture, error.png, with
16 words". The menu reads them out.

| From | What |
| --- | --- |
| The app | The words, read on the device from exactly the picture that is sent |
| The server | The words beside the file in a channel, for its search, and taking them out later |

## The check before an update

For [#847](https://github.com/Sinoffate/null9/issues/847), which is step 1 of "Try an update first".

![While the new version is tried](desktop-try-running.png)

- **Four steps,** each with its own sign. The first two change nothing, and the third says that calls end.
- **The bar has no percent,** because nobody knows how long the check takes.

![A version that doesn't start](desktop-try-failed.png)

- **It says first what did not happen:** nothing was updated, and nobody was sent away.
- **The reason is not shown.** It stands in the helper's log on the machine, because it can have contents of the database.

![Too little room for the check](desktop-try-space.png)

- **Making room** is the first button. "Update without the check…" asks again, and for the password.
- **No sizes are shown,** because the helper sends only fixed words.

![The check in all its states](desktop-try-states.png)

- **"It took too long"** is not "it doesn't start". The page keeps the two apart.
- **The command** in the picture is an example. [#847](https://github.com/Sinoffate/null9/issues/847) picks its name.

![The check, a version that doesn't start and too little room on Android](android-try.png)

**Keyboard and screen reader:** the steps are a list, and a screen reader says "Try whether it starts on your data, now, 2 of 4". Each change is announced once. How it
ended is an alert.

| From | What |
| --- | --- |
| The helper, in fixed words | Which step it is at, and how it ended: it starts, it doesn't, too little room, too long, or cut short |
| | How long the change of the database took on the copy |
| | That it knows the check, so that an older helper gets the note |
| The server | A second kind of request, "without the check". Like the first, it carries nothing else |

After too little room, "Update without the check" has to work at once. So a check that ended that way must not count for the 10 minutes that
the helper waits between two updates.

## In the other interfaces

Long files, decisions and saving open as in the normal view, because "Kept here" and the channel settings are shared by all of them. The
question for free times and the button for the form stand where that interface shows messages and its message box. The command line gets
`/decisions`, `/free` and `/form`.

## Beyond the plan

1. **"Break long lines"** and going to a line by its number in an open file.
2. **A link to a line** gives nothing away to someone who can't see it.
3. **Decisions that replace another** give it back when their mark is taken off.
4. **"Find a time" and the game night vote** share one entry and one window. The plan had a button from one to the other.
5. **People who can only if need be** are asked, and not put down as coming.
6. **The page never lists who can't.** It names who can, and who hasn't answered.
7. **A field for a file** can stay empty for someone who may not attach files.
8. **Whoever switches on "Only with the form"** reads that webhooks and bots can't post any more.
9. **Going on after a stop** works for a day, with what the channel had when it began, and doesn't tell the channel twice.
10. **Pictures of people** are not in a saved copy.
11. **Words can be taken out** of a picture that was already sent.
12. **"It took too long" and "cut short"** are results of their own for the check before an update.
