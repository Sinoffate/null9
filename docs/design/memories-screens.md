# Screens for memories

**Status:** Proposals for release 0.5.3
([#571](https://github.com/Sinoffate/null9/issues/571)). The project owner has not seen them
yet. What each part does comes from the plan in
[pull request 549](https://github.com/Sinoffate/null9/pull/549), which is still in review. What
the screens added to it is listed under [beyond the plan](#beyond-the-plan).

The rules from [main screens](main-screens.md) and [game nights](game-night-screens.md) hold here
too.

## Rules for these screens

- **Whoever it is about has the last word.** They are told, and one press takes it out. The app asks
  for no reason, and does not tell others who did it.
- **Hidden things leave no trace.** Someone who can't see a channel gets no gap, no number and no
  "hidden" for what comes from it. The server checks this, not the app.
- **Nothing is ranked.** No page compares people with each other.
- **Private messages stay out.** Nothing from them can go on the wall or into the quote book.
- **On an older server,** none of this is there.

## Where to find them

| What | On a computer | On Android |
| --- | --- | --- |
| Photo wall, quote book and stats | "Memories" above the channels, below "Events", with one tab for each | The same |
| Adding a picture or a quote | The menu of a message | Hold the message |

"Memories" has no number beside it, because nothing there waits for anyone.

## Photo wall

For [#577](https://github.com/Sinoffate/null9/issues/577).

![Putting a picture on the wall from the menu of its message](desktop-wall-put.png)

- **"Put on the wall"** stands below "Pin to this channel", for messages with a picture or a video
  clip. It is there for everyone who may write in that channel, and not in a timeout.
- **With several pictures in one message,** the menu of the message puts up all of them. In an
  opened picture, "Put on the wall" takes only that one.
- **It asks nothing first.** A line at the bottom says that it is on the wall and that the person who posted
  it is told, with "Undo". If it is undone within 10 seconds, nobody is told.

![The wall, with a picture from a year ago, two months, a clip and a covered picture](desktop-wall.png)

- **By month,** newest first, by the day the message was sent and not the day it was put up. Months
  follow the reader's time zone.
- **"A year ago today"** shows one picture from the wall that was posted on this day last year. If
  there are several, it is the first of that day. Without one, that part is not there.
- **The columns** follow the width: 4 here, 2 on a phone, and never narrower than 150 pixels. A picture is cut
  to fit its tile and whole once opened.
- **Older months** load while scrolling.
- **A clip** is a file to download, with its name and size.
- **A picture hidden as a [spoiler](https://github.com/Sinoffate/null9/issues/607)** stays covered
  here too, until the reader presses it.

![An opened picture](desktop-wall-picture.png)

- **The opened picture** says who posted it, where and when, and who put it on the wall. The arrow keys
  go to the next one, and Escape closes it.
- **"Show message"** goes to it in its channel.
- **"Take off the wall"** is there for the person who posted it, the one who put it up, and those who may manage
  messages. It works at once, with "Undo".
- **Everyone else** has "It shows me. Take it off", as in a
  [recap](https://github.com/Sinoffate/null9/pull/664). The person who posted it reads that it
  was taken off, and not by whom.

![Being told, the menu, right after, taken off for good, empty, without the permission, not loaded, and for others](desktop-wall-states.png)

- **Being told** happens once for each picture, in the app and as a notification. Nobody is told about their own
  press.
- **If the person who posted it takes it off,** only they can put it back. The same goes for "It shows
  me". For everyone else the entry in the menu is gone. If someone else took it off, anyone can
  put it back.
- **Deleting the message** or the account takes it off the wall. If it is open at that moment, it closes
  and the wall says "This picture is no longer on the wall".
- **An empty wall** is the same for someone who can't see any of its channels.
- A screen reader reads a tile as "Picture by Tess, 30 December, in raids", and with the text that the message
  has. A month is a heading.

![The wall, the menu, an opened picture and an empty wall on Android](android-wall.png)

| From | What |
| --- | --- |
| The server | The pictures that this person can see, by month, with the message, who posted it and who put it up, live |
| | The picture for this day of the year, by the reader's time zone |
| | For each message, whether its pictures are on the wall, and whether this person may put them up or take them off |
| | Telling the person who posted it |

## Beyond the plan

These points came up while drawing. `planner` and `security-engineer` have not agreed to them yet.

1. **A picture that its poster took off** can only be put back by them. Without this, someone else
   could put it up again at once.
2. **"It shows me. Take it off"** is there for everyone who can see a picture. The app can't know who is in
   it, so anyone can take one down. We think that is better than a page that someone can't get off.
