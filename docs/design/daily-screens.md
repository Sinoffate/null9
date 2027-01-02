# Screens for small daily features

**Status:** Proposals for the group "Every day", which comes after release 0.5.1. The project
owner agreed to [what each feature does](https://github.com/Sinoffate/null9/pull/560) on 2026-12-30,
and has been sent the first drawings. The features for calls and streams in the same group have [screens of
their own](https://github.com/Sinoffate/null9/pull/663). What the screens added is listed under [beyond the plan](#beyond-the-plan).

The rules from [main screens](main-screens.md) and [messages and cameras](social-screens.md) hold here
too.

## Rules for these screens

- **Only what the person can see now** is listed, on every one of these pages. Something they lose access
  to goes away while the page is open.
- **Order is by time or by name.** Nothing is sorted by what someone might like.
- **What only you see says so** where it could be doubted, as with a favorite person.
- **On an older server,** a button for something it can't do is not there. A page about several servers
  names the one that is missing.

## Where to find them

| What | On a computer | On Android |
| --- | --- | --- |
| [Quick switcher](#quick-switcher) | Ctrl+K | The search button |
| [Times](#times), [spoilers](#spoilers) | The plus in the message box, `/time` and `\|\|text\|\|` | The same |
| [Files and links](#files-and-links) | "Kept here", the pin at the top of a channel, and the channel's menu | The same |
| [Catch up](#catch-up) | The tray at the top, beside the search, with the number of entries | The same |
| [Favorites](#favorites) | Above the channels, below the pages and conversations | The same |

The plus has its entries in groups, with a line between them: files, then what asks others something, then what
goes into the text.

"Catch up" and the switcher stand outside the channel list, because they are about all servers.

## Quick switcher

For [#605](https://github.com/Sinoffate/null9/issues/605).

![Finding a channel with a few letters](desktop-switcher.png)

- **Each row** has the kind of place, its name, and the server it is on. Someone who is on two of the
  servers has a row for each.
- **The order:** names that begin with the letters, then names with a word that does, then all others that contain
  them. Within each, the place visited last comes first, and the rest are by name. Capitals and accents don't matter.
- **The keyboard** stays in the box. The arrow keys move the mark, Enter goes there, and Escape or a second
  Ctrl+K closes it. The focus then goes back to where it was. Ctrl+K also works while writing a message, and what was
  typed stays.
- **Finding it:** the search page has "Jump to a channel or person" at the top until someone searches, with the key
  at its right, or without one if the person cleared it. The tooltip of the search button and the list of hotkeys name
  Ctrl+K too.
- **"Search messages for…"** is always the last row once something is typed. It opens the search with the words filled in. Nothing is sent
  before that press.
- **During a call** the box never covers the call panel, and mute, deafen and leave work while it is open.

![Just opened, a voice channel, people, nothing found, and a server that can't be reached](desktop-switcher-states.png)

- **A voice channel** takes two presses. The first shows who is there and whether the microphone will be on or
  muted. The second joins. The mark moves to "Join Workshop" by itself, but a key that is held down, or
  a second Enter within 300 ms, does nothing. In another call, the button says "Move to Workshop".
  Someone who shares is asked first, as [always](main-screens.md#joining-a-voice-channel).
- **The channel of the call** opens at the first press, because nothing changes.
- **A channel that the person may not join** has only "Open without joining", with the reason.
- **A stream** opens for watching. That turns on no microphone.
- **A person** opens the private messages with them, or their profile if they can't be written to: the
  person blocked them, they take no messages from the person, or this device has no private messages yet. The row
  says which of the two it opens.
- **Private groups** are found by their name, and so is someone who is on none of the servers any more but has
  written with the person. Requests are not, because the name of someone new could be anything.
- **"Visited last"** has up to 5 places and leaves out the one that is open. "Unread" has up to 10, newest first. Muted
  channels are only there if they mention the person. Private messages are there too, with the number of unread ones,
  but not muted conversations or requests. Channels whose messages came before the app started are last, because
  the server does not say when that was.
- A screen reader hears "netcode, text channel, nullHybrid, 1 of 5", and the number of results when typing stops.

![The channel list, the switcher just opened, results, and a voice channel on Android](android-switcher.png)

| From | What |
| --- | --- |
| The app | The channels, streams and people of every server it is signed in to, and the private conversations on this device, from memory |
| | The places visited last, kept on this device only |
| The server | Nothing new |

## Times

For [#606](https://github.com/Sinoffate/null9/issues/606).

![Choosing a day and a time](desktop-time-add.png)

- **"Add a time"** opens this. Days that are over are dimmed, but can be chosen, because people also write about
  what was. It starts at the next full hour. `/time 18:00` fills in the time, and `/time` alone opens the window.
- **The clock** follows the system, with 24 or 12 hours, and so does the first day of the week.
- **"Your message will say"** shows the result before it is added.

![Times in messages, one with its full date, and one in the message box](desktop-time.png)

- **In a message** the time has a border and a clock, so that it doesn't look like something someone typed. "Today", "tomorrow"
  and "yesterday" are in words, and up to 6 days ahead or back the weekday stands first.
- **Hovering, the keyboard's focus or a long press** shows the full date. "Copy the time" is in the menu of the message, and gives
  the time with its zone.
- **In the message box** it is one piece: one press of Backspace takes it out, and a click opens the window
  again.
- **On a narrow screen** it breaks between the time and "in 3 days", never inside either.

![In another time zone, soon and past, another year, a notification, a change of the clocks, and an older app](desktop-time-states.png)

- **"In 12 minutes"** changes each minute within the hour, and each hour before that. It has no color of its own when it is near,
  and nothing tells people that the moment has come. That is what [events](game-night-screens.md#events) are for.
- **When the clocks change,** a time can be missing or come twice. The window says which one it takes: the
  next that exists, or the first of the two.
- **A time that the app can't read** stays the text that was sent.
- A screen reader reads "Saturday, 2 January, 18:00, in 3 days" as part of the sentence. Changes are not announced.

| From | What |
| --- | --- |
| The app | The text of the time in UTC, which is all that says when it is |
| The server | Nothing new. It stores the message as typed |

## Files and links

For [#608](https://github.com/Sinoffate/null9/issues/608).

![Everything that was shared in a channel, beside it](desktop-channel-files.png)

- **"Kept here"** is one button and one panel for what a channel collects. "Pins" and "Files" are its tabs, and the
  [pinned messages](social-screens.md#pinned-messages) move into it. So the top of a channel gets no
  button for each new thing. It opens on the tab that was used last in this channel.
- **"Files"** has the links and voice messages too, and says so in its search and under "Kind".
- **Newest first,** under "Today", "Yesterday", the month, and the year once it is another one. More loads while scrolling.
- **"Show in chat"** goes to the message and marks it, as a search result does. It is in the menu of each row, with saving and opening. A click on a row
  opens a picture large, a link in the browser, and plays a voice message in its place.
- **A link** shows the words that it had in the message, if any, and always the site it goes to. Null9 opens none of them to get a title.
  The [rules for links](main-screens.md#text-channel) hold, so a misleading one asks first.
- **The same link twice** stands there twice, because each has its own message.
- **"From"** offers everyone who has sent something here, also those who have left, as "Deleted account".

![The same list with the room of the channel](desktop-channel-files-wide.png)

- **"Make wider"** gives it the room of the channel, for looking through a lot. The kinds then stand in a row, and
  each entry has its two buttons. "Make narrower" and closing go back to the same message in the channel.
- **In a narrow window** the panel takes that room by itself, as a thread does.

![Only pictures, two filters, nothing found, all tabs, an empty channel, not loaded, and private messages](desktop-channel-files-states.png)

- **Pictures** alone stand in a grid. Under each kind, the days and months stay.
- **A picture that is a spoiler** stays covered, and neither its name nor a small version shows. A
  link in a spoiler is "Link hidden as a spoiler", with its site left out.
- **New files** while the page is open come in at the top if the person is there. Otherwise "1 new" stands above.
- **Tasks, counters and notes** get a tab when they are built, and only in a channel that has one.
- **In private messages** the list comes later, once the app can make it from what is on the device. It then says where that begins.

![The list, only pictures, the menu of a file, and an empty channel on Android](android-channel-files.png)

| From | What |
| --- | --- |
| The server | The files and links of a channel in pages, by kind, person and name |
| | For each: its message, sender and time, and whether it is a spoiler. For a spoiler, neither name nor address |
| | News when one is added or deleted, and when the person loses access |

## Catch up

For [#610](https://github.com/Sinoffate/null9/issues/610).

![What was meant for someone, on all servers](desktop-catch-up.png)

- **The channel with the newest entry** comes first, and in each channel the newest entry. New ones wait behind "2 new" while someone
  reads, so that nothing moves under the mouse.
- **Why it is here** is in words on each: "Mentioned you", "Replied to you", "In a thread you follow" or "Open poll". A mention
  of a role says "Mentioned Builders". Several replies in one thread are one entry, "and 3 more".
- **A press on an entry** opens the message, and the entry is gone. Coming back leads to the same place on the page.
- **The tick** takes away that entry alone. The keyboard has Space for it, and the arrow keys to move.
- **Reading a message in its channel** takes its entry out too. A poll stays until the person answers it, it ends, or it is
  ticked off.
- **Private messages** are one line on top. The tray's number leaves them out, because they have their own.
  In [streamer mode](main-screens.md#streamer-mode) the line has no names.
- **The number** in the tray counts entries, and ends at "99+". Without any, the tray has none.

![Ticked off, all seen, nothing, the end of the page, servers that are missing, and a spoiler](desktop-catch-up-states.png)

- **"Undo"** stands where the entry was, until the person does something else, or for 10 seconds. A screen reader says "Seen, undo available",
  and the focus goes to the next entry.
- **"All seen"** asks nothing, because it can be undone and marks no channel as read. It doesn't touch what came
  in after the page was opened, nor servers that can't be reached.
- **Muted channels** show mentions only.

![The page and the end of it on Android, and the menus of a favorite and a channel](android-catch-up.png)

| From | What |
| --- | --- |
| Each server | The person's mentions, replies and open polls of the last 30 days that they can see and have not seen |
| | Ticking off one, or all up to a moment, and taking that back, the same on every device |
| | News when an entry comes or goes |
| The app | The line about private messages |

## Favorites

For [#620](https://github.com/Sinoffate/null9/issues/620).

![Favorites above the other channels, and the menu that adds one](desktop-favorites.png)

- **Adding:** "Add to favorites" is in the menu of a channel. For a person it is in the group "Only for you" of their
  menu, which holds what nobody else learns of. It goes to the end of the list. "Take out of favorites" is in the same place.
- **Without any favorite** the heading is not there. Nothing advertises it.
- **A channel** looks and works as below, with its unread marks and the same menu. A voice channel says how many people
  are in it, and a press joins it, as anywhere in the list.
- **A person** shows whether they are online, or their status. A press opens the private messages with them, or the profile if they can't
  be written to. Unread private messages have their number.
- **Order:** dragging, Ctrl+Shift+Up or Down, or "Move up" and "Move down" on Android. It works as for
  [channels](main-screens.md#arranging-channels), but needs no permission, because only this person's list changes. A channel dragged
  from below into the favorites is added, and stays where it was.

![Dragging, closed, unread and offline, in a call, adding a person, and what is said the first time](desktop-favorites-states.png)

- **The heading** closes the list like a [group of channels](https://github.com/Sinoffate/null9/pull/546).
- **On this device only** is said once for people. Settings on all devices never have them.
- **Blocking someone,** or their leaving the server, takes them out. So does losing access to a channel. If access comes
  back, the channel does too.
- A screen reader says "Favorites, 4", then each as below with "favorite" after it, so that the two rows of one
  channel can be told apart.

| From | What |
| --- | --- |
| The app | The list of people and their places, on this device |
| The server | The list of channels with their places, as one of the [settings on all devices](https://github.com/Sinoffate/null9/pull/556) |

## Spoilers

For [#607](https://github.com/Sinoffate/null9/issues/607).

![Hiding selected text from the plus menu](desktop-spoiler-write.png)

- **"Hide as a spoiler"** hides the selected text. With nothing selected it adds the bars, with the cursor between them. In the message
  box the text stays readable, on the gray of a spoiler.
- **A picture** has a switch below its name before it is sent.

![Hidden text, text that someone opened, and a hidden picture](desktop-spoilers.png)

- **A press shows it,** and another covers text again. Its tooltip is "Spoiler. Press to show". Leaving the channel covers everything.
- **The bar is as long as the text,** so that nothing jumps when it opens. That tells how long it is, and no more.
- **A picture** has its real shape while it is covered, with its size, and is loaded after the press. "Hide" covers it again.
- **Gray, not a blur.** A blur gives away colors and shapes.
- **By keyboard,** each one is a button. A screen reader says "Spoiler, hidden", and reads the text only after it was opened.

![A picture being sent, opened, a notification, a search result, a link, and an older app](desktop-spoiler-states.png)

- **Notifications** say "[Spoiler]", and never have an opening button.
- **In search, pins, replies, threads and Catch up** it is covered, and a press opens it there. A search finds the message, but the
  bar also hides the word that fit.
- **Inside a spoiler,** links, names and emoji are covered too, and no preview of a link shows. A mention still tells the person, because
  they are asked to look.
- **Copying the message** copies the bars with the text. A selection across a covered spoiler copies "[Spoiler]".
- **Whoever wrote it** sees it covered as well, so that they notice what they hid.

![Adding a time, its full date, hiding text, and spoilers on Android](android-times-spoilers.png)

| From | What |
| --- | --- |
| The app | The bars in the text, and the covering everywhere |
| The server | Whether a picture is a spoiler, its shape and its size |
| | "[Spoiler]" in place of the text in every notification that it writes |

## In the other interfaces

Ctrl+K, times and spoilers work in all of them, because they belong to the box and the messages that all share. "Catch up"
joins the way to search and threads, with its number, and opens in the normal view. "Kept here" is in the menu of a channel. Favorites come
first in the order of channels, and nothing else changes. The command line gets `/go`, `/catchup`, `/files` and `/time`.

## Beyond the plan

`planner` agreed to the first three on 2026-12-30.

1. **"Add a time" and "Hide as a spoiler" are in the plus menu,** not buttons of their own. The message box
   already has four, and a phone has no room for more.
2. **The switcher ends with a way to the search,** because on Android it opens from the search button.
3. **Reading a message in its channel** takes it off Catch up.
4. **A second Enter within 300 ms** doesn't join a voice channel, so that a double press is harmless.
5. **Whoever wrote a spoiler** sees it covered too.
6. **Files and links share a panel with the pins,** in place of a page and a button of their own.
