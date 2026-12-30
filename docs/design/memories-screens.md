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
| Badges | A person's profile | The same |
| Giving a badge | The menu of a person | The same |
| Making badges | The server's settings, "Badges" | The same |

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

## Quote book

For [#579](https://github.com/Sinoffate/null9/issues/579).

![Saving a message from its menu](desktop-quote-save.png)

- **"Save as a quote"** stands below "Pin to this channel", for messages with 1 to 300 characters of text.
  A longer message has no such line. It is there for everyone who may write in that channel, and not in a timeout.
- **It takes the whole message,** word for word, and asks nothing first. A line says that it is in the book
  and that the person is told, with "Undo" for 10 seconds, as on the wall.
- **The book points to the message** and keeps no copy. If the message is edited, the quote has the new
  words. If it is deleted, the quote is gone.

![The quote book](desktop-quotes.png)

- **The newest first,** by the day it was said. Two columns on a computer, one on a phone, and older ones
  load while scrolling.
- **Below each quote** stands who said it, the day, and either the channel it is from or who typed it.
- **The search** of Null9 finds the message as before. The book has no search of its own at first.

![Typing a quote](desktop-quote-add.png)

- **"Add a quote"** is for something that was said out loud. It takes up to 300 characters, a member of this
  server, and a day that is not in the future. It starts with today.
- **Only members** can be named, because only they are told and can take it out.
- **All members read it,** and the window says so before it is sent.
- What was typed stays until it is sent or thrown away.

![A random quote](desktop-quote-random.png)

- **"Random one"** opens one of the quotes that this person can see, and "Another one" never repeats the
  one before. It is there from two quotes on. Nothing is sent to anyone.

![Being told, taking it out, the menus, not wanting to be quoted, empty, not loaded, and a name that is not here](desktop-quote-states.png)

- **The person quoted** is told once for each quote, in the app and as a notification. Nobody is told about their
  own words that they saved themselves.
- **"Take it out"** is the one place that asks first, because it can't be undone. After it, the same message
  can't be saved again by anyone, and the line is gone from its menu. Others are not told.
- **A typed quote** that was taken out can be typed again, because the server keeps nothing to compare it
  with. The person is told again, and can turn off "Others may quote me".
- **"Others may quote me"** is one switch for each server, on the page of the profile in the settings. It is
  on at first.
- **Whoever saved it,** and those who may manage messages, can remove a quote. That is not for good.
- **If the person leaves the server,** quotes that others typed are removed, because the person could no
  longer see them. Those from messages stay, as the messages do.
- A screen reader reads the words first, then "Dax, today, from raids".

![The book, the menu, typing one and a random one on Android](android-quotes.png)

| From | What |
| --- | --- |
| The server | The quotes that this person can see, with who said it, the day, and the channel or who typed it, live |
| | One of them at random |
| | For each message, whether it is in the book, and whether this person may save it |
| | Telling the person quoted, and remembering which messages were taken out for good |
| | Whether someone may be quoted. It refuses a quote if not |

## Badges

For [#581](https://github.com/Sinoffate/null9/issues/581). The plan calls them achievements. In the app
they are "badges", because Null9 doesn't watch what anyone achieves.

![Badges on a profile, with one of them open](desktop-badges-profile.png)

- **On a profile** they stand below the roles, with emoji and name. A press opens what it was for, who gave it
  and on which day. The first one is not open by itself.
- **Only for this server.** Someone who opens the profile from another server doesn't see them.
- **They stand nowhere else,** not beside a name in a chat or a call. Otherwise long names would push
  everything else aside.
- **Without a badge** that part of the profile is not there.

![Choosing a badge and saying what for](desktop-badges-give.png)

- **"Give a badge…"** is in the menu of a person, below "Write a private message", and only for people with the new
  permission. One can be given to oneself.
- **A badge** has an emoji, also one of the [server's own](social-screens.md), and a name of 1 to 30
  characters. **What for** belongs to each time it is given, takes 1 to 150 characters, and is needed.
- **"New badge"** makes one in the same window and chooses it.
- **"Given before"** marks one that this person has or had. It can't be given to them again.

![The badges of a server, in its settings](desktop-badges-settings.png)

- **The page "Badges"** in the server's settings is there for people with the permission. A server has up to
  50 badges, in the order in which they were made.
- **The log of the server** says who made, gave, took away and deleted which badge. It does not say
  what for, and not what the person answered.

![Getting one, one's own profile, giving it back, a new badge, who has it, deleting, without the permission, none yet, and a name that is taken](desktop-badges-states.png)

- **The person is asked first.** Until they press "Show it", the badge is on no profile. Without an
  answer it waits, on the person's own profile, for as long as they like.
- **"No, thanks", "Hide it" and no answer** look the same to others: "Not shown". The person who gave
  it isn't told either.
- **A hidden badge** stays on the person's own profile with a crossed-out eye, and "Show it" brings it
  back. "Give it back" removes it for good.
- **Name and emoji** can be changed only while nobody has been given the badge. Otherwise someone who agreed to one
  badge could end up with another.
- **"Take away"** removes it from one person. They are not told, and it can't be given to them again.
- **If the person leaves the server,** their badges are deleted. If the one who gave it deletes the account, it
  stays and the name is left out.
- A screen reader reads "Badges, 3. Lost again, for walking past the exit four times in one evening, from Mako".
  The emoji is not read.

![A profile, giving a badge, one's own profile and the settings on Android](android-badges.png)

| From | What |
| --- | --- |
| The server | A permission to make and give badges |
| | The badges of the server, and those that a person shows. For oneself also the hidden and unanswered ones |
| | Whether a badge can be given to someone, without a reason if not |
| | Telling the person who gets one |

## Beyond the plan

These points came up while drawing. `planner` and `security-engineer` have not agreed to them yet.

1. **A picture that its poster took off** can only be put back by them. Without this, someone else
   could put it up again at once.
2. **"It shows me. Take it off"** is there for everyone who can see a picture. The app can't know who is in
   it, so anyone can take one down. We think that is better than a page that someone can't get off.
3. **"Others may quote me"** is a switch that the plan does not have. A typed quote can be false or mean,
   and every member reads it until the person takes it out. It is on at first, because the person is
   told each time.
4. **Quotes that others typed go away** when the person leaves the server.
5. **Up to 300 characters.** A quote book of long messages is hard to read.
6. **A badge shows only after the person agreed.** The plan says that a person can hide or refuse it, but
   not that it waits for them. Its own rule says that pages show nobody who did not agree.
7. **A badge that was given** keeps its name and emoji, and nobody gets the same one twice.
