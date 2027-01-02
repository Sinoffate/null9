# Screens for memories

**Status:** Proposals for release 0.5.3
([#571](https://github.com/Sinoffate/null9/issues/571)). The project owner has not seen them
yet. What each part does comes from the
[plan for game nights](../plans/game-nights.md#053-memories). What the screens added to it is
listed under [beyond the plan](#beyond-the-plan).

The rules from [main screens](main-screens.md) and [game nights](game-night-screens.md) hold here
too.

## Rules for these screens

- **Whoever it is about has the last word.** They are told or asked, and one press takes it out or says
  no. The app asks for no reason, and does not tell others who did it.
- **Hidden things leave no trace.** Someone who can't see a channel gets no gap, no number and no
  "hidden" for what comes from it. The server checks this, not the app.
- **Nothing is ranked.** No page compares people with each other.
- **Private messages stay out.** Nothing from them can go on the wall or into the quote book.
- **During a call,** mute, deafen and leave are never covered. On a computer they stay in the list of channels. On a
  phone every page and every sheet from below ends above them.
- **Notifications** say who did what and on which server, such as "Mako saved something you said". They never hold the
  quote, the picture or the name of a badge, so a locked phone doesn't show them.
- **On an older server,** none of this is there.

## Where to find them

| What | On a computer | On Android |
| --- | --- | --- |
| Photo wall, quote book and stats | "Memories", the last of the lines above the channels, with one tab for each | The same |
| Adding a picture or a quote | The menu of a message, "Keep" | Hold the message, "Keep" |
| Badges | A person's profile | The same |
| Giving a badge | The menu of a person, "Roles and badges" | The same |
| Making badges | The server's settings, "Badges" | The same |
| One's own days to celebrate | The settings, "Profile" | The same |
| Whether one is quoted, in recaps or in the stats | The settings, "Profile" | The same |
| The channel for celebrations | The server's settings, "Server" | The same |

These places come from the map of the whole app that `ux-engineer` keeps, so that no feature adds a button of its own
to the main window. "Memories" has no number beside it, because nothing there waits for anyone. A tab that a
server doesn't have is not there. The line is called "Memories" from the first tab on, and with a single one the page
has no row of tabs.

**An empty tab** is there only for someone who can fill it. Someone who may not write in any channel, or is in a timeout,
does not see "Photos" or "Quotes" while they are empty.

## Photo wall

For [#577](https://github.com/Sinoffate/null9/issues/577).

![Putting a picture on the wall from the menu of its message](desktop-wall-put.png)

- **"Put on the wall"** is in the group "Keep" of the menu, for messages with a picture or a video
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
- **It never covers the call.** On a computer it fills the place of the channel, and on a phone the call stays below it.
  Today the app covers the call with an opened picture. That is
  [#697](https://github.com/Sinoffate/null9/issues/697).
- **The arrow down to a line** saves the picture.
- **"Show message"** goes to it in its channel.
- **"Take off the wall"** is there for the person who posted it, the one who put it up, and those who may manage
  messages. It works at once, with "Undo".
- **Everyone else** has "It shows me. Take it off", as in a
  [recap](https://github.com/Sinoffate/null9/pull/664). The person who posted it reads that it
  was taken off, and not by whom.
- **"It shows me" works 20 times a day** for each person, so that nobody can empty the wall. After that the app says
  "You can do this again tomorrow. Someone who may manage messages can help today."
  The server's log says that a picture was taken off this way, and not by whom.

![Being told, the menu, right after, taken off for good, empty, not loaded, and for others](desktop-wall-states.png)

- **Being told** happens once for each picture, in the app and as a notification. Nobody is told about their own
  press.
- **If the person who posted it takes it off,** only they can put it back. For everyone else the entry in
  "Keep" is gone.
- **After "It shows me",** nobody can put it back, not even the person who posted it or those who may manage
  messages. Only whoever pressed it has "Undo", for 10 seconds.
- **If someone else took it off** with "Take off the wall", anyone can put it back.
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

- **"Save as a quote"** is in the group "Keep" of the menu, for messages with 1 to 300 characters of text.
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
- **Only members** can be named, because only they can be asked.
- **The person quoted is asked first.** Until they say yes, the quote is not in the book, and nothing there
  shows that one is waiting. After a yes, all members read it. The window says both before it is sent.
- **One's own words** need no yes and show at once.
- **"Undo"** is there for 10 seconds and takes the question back.
- What was typed stays until it is sent or thrown away.

![A random quote](desktop-quote-random.png)

- **"Random one"** opens one of the quotes that this person can see, and "Another one" never repeats the
  one before. It is there from two quotes on. Nothing is sent to anyone.

![Being told, taking it out, the menus, not wanting to be quoted, empty, not loaded, and a name that is not here](desktop-quote-states.png)

- **From a message,** the quote shows at once, and the person quoted is told once, in the app and as a
  notification. Nobody is told about their own words that they saved themselves.
- **Typed by someone else,** the person is asked in the same way, with "No, thanks" and "Yes, add it". Whoever
  typed it is not told about a no. It looks the same as no answer yet.
- **A question without an answer** ends after 30 days.
- **Three a day.** Nobody can ask the same person more often, whatever the answers were, so that a limit never
  gives away a no. Then the window says "You can ask Tess again tomorrow."
- **"Take it out"** is the one place that asks first, because it can't be undone. After it, the same message
  can't be saved again by anyone, and the line is gone from its menu. Others are not told.
- **A typed quote** that was refused or taken out can be typed again, because the server keeps nothing to
  compare it with. The person is asked again, and can turn off "Others may quote me".
- **"Others may quote me"** is one switch for each server, on the page "Profile" in the settings. It is
  on at first, and counts for both kinds of quotes. Turning it off also ends the questions that wait,
  and takes out the quotes of that person that others typed. Those from messages stay until the person takes them out.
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
| | Asking the person about a typed quote, which nobody else gets before the yes |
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

![The menu of a person, with "Roles and badges" open](desktop-badges-menu.png)

![Choosing a badge and saying what for](desktop-badges-give.png)

- **"Give a badge…"** is in the menu of a person, in the group "Roles and badges", and only for people with the new
  permission. For others that group is called "Roles". One can be given to oneself.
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
  it isn't told either. A badge from someone whom the person has blocked counts as refused, and the person never
  hears of it.
- **If an emoji of the server is removed,** a badge that uses it shows its name between colons.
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

## Celebrations

For [#583](https://github.com/Sinoffate/null9/issues/583). `security-engineer` agreed
to a day and a month, without a year and without ever calling it a birthday, as the rules on
[children's privacy](../childrens-privacy.md#rules-for-every-feature) ask.

![A small celebration in a channel](desktop-celebration.png)

- **One message for the day,** at 9:00 by the server's clock, with everyone who has a day. It has no
  mention and no sound of its own. Without anything to celebrate, there is no message.
- **People answer with reactions,** as on any message. There is no button to congratulate.
- **The paper** falls once, for 2 seconds, when someone first sees the message, and then lies still. It is always
  beside the words. With reduced motion it never moves.

![A person's own days, in their settings](desktop-celebration-days.png)

- **"Days to celebrate"** is part of the page "Profile" in the settings. Up to 5 for each server.
- **Nobody else can add one,** and nobody sees the list. Others only read the message on the day.
- **"Celebrate my years as a member"** is one switch for each server, off at first.

![Adding a day](desktop-celebration-add.png)

- **A day and a month,** and never a year. The app doesn't suggest what the day could be, and never says
  "birthday".
- **The words** take 1 to 60 characters. They are needed, because a day without them would make people guess.
- **Before it is added,** the window names the channel in which everyone will read it. If the person
  can't see that channel or may not write in it, the window says that the day won't be shown there, because the server leaves
  their words out.

![One day, the menu, the server's setting, no days yet, no channel, not saved, 29 February, and an older app](desktop-celebration-states.png)

- **"Take mine out"** removes the entry at once. If it was the only one, the message is gone. The day stays
  in the settings for next year.
- **Whoever may manage messages** can delete the message, as any other.
- **The channel** is off at first. It is picked on the page "Server" of the server's settings.
- **Removing a day,** leaving the server or deleting the account takes it out of earlier messages too.

![A celebration, one's own days and adding one on Android](android-celebration.png)

| From | What |
| --- | --- |
| The server | A message for the day with names and words, live, and a line of text for older apps |
| | One's own days and the switch, and nobody else's |
| | The channel for celebrations, and whether this person can see it |

## Stats

For [#715](https://github.com/Sinoffate/null9/issues/715). `security-engineer` agreed to it with conditions, which are
in here.

![What is counted, before joining](desktop-stats-join.png)

- **Someone who has not joined in** sees only this page, and none of the numbers. The page does not say who has
  joined, or how many.
- **It names everything that is kept,** and that whoever runs the server could look at it. The switch "Count me in the
  stats" in the settings opens the same page before it turns on. Nothing else in the app asks people to join.
- **Later changes** to what is counted need a new yes. Until then, nothing new is counted for that person.

![The stats of a month](desktop-stats.png)

- **"Everyone"** is the sum of the hours of all who joined in. It shows only if at least three people were
  counted in that month. With two, each could work out the hours of the other.
- **Rounded to tens,** or "under 10", are the hours of the group and of the games. Otherwise people could still work
  out what one person added. The server rounds them, not the app.
- **One's own hours** are seen only by that person. There is no list of who was there most.
- **"Most played"** shows up to 5 games that at least three of those people played in that month. A game with fewer is
  left out. The bars all have one color, and each has its number. Games with the same number stand by name.
- **"Longest calls"** shows up to 10, with the month and the pictures of those who joined in. A press on
  the pictures opens the names. A call shows only to people who can see its channel.
- **The arrows** go through the months, back to the first one counted, and at most a year. The longest calls
  stay the same.
- **After a year,** the totals of a month are deleted, and so is a call in the list.
- **The next month** starts at midnight by the server's clock.

![Nobody else yet, too few people, a game with too few players, a month without calls, games not counted, the menu, leaving, and not loaded](desktop-stats-states.png)

- **"Leave and delete"** works at once. The person sees the page from before joining again, and a new start
  counts from zero. A long call in which fewer than two names are left goes off the list. The totals of games
  stay until their year is over, because they hold no names.
- **Games** count only for people who show which one they play. "Change this…" opens that setting.
- A screen reader reads a game as "Deep Rock Galactic, about 60 hours".

![Before joining, the stats, nothing to count yet and leaving on Android](android-stats.png)

| From | What |
| --- | --- |
| The server | Whether this person has joined in |
| | Only then: the rounded hours of a month and of its games, if enough people were counted, the longest calls that they may see, and one's own hours |
| | Which months have numbers |

## In the other interfaces

They need a way in and nothing new to look at. "Memories" and profiles open in the normal view, with the
usual way back. The command line gets `/wall`, `/quotes` and `/stats`, which open those pages, and `/quote`, which prints a
random one.

## Beyond the plan

These points came up while drawing and in the reviews. `planner` agreed to them on 2026-12-30, and the plan now says
the same. `security-engineer` agreed to them on the same day, with conditions that are in here.

1. **A picture that its poster took off** can only be put back by them. Without this, someone else
   could put it up again at once.
2. **"It shows me. Take it off"** is there for everyone who can see a picture. The app can't know who is in
   it, so anyone can take one down. We think that is better than a page that someone can't get off.
   Nobody can put it back, and each person can do it 20 times a day.
3. **A typed quote waits for a yes,** because it can be false or mean. One from a message shows at once. The
   switch "Others may quote me" covers both, and is on at first, because the person is told or asked each time.
4. **Quotes that others typed go away** when the person leaves the server.
5. **Up to 300 characters.** A quote book of long messages is hard to read.
6. **A badge shows only after the person agreed.** The plan says that a person can hide or refuse it, but
   not that it waits for them. Its own rule says that pages show nobody who did not agree.
7. **A badge that was given** keeps its name and emoji, and nobody gets the same one twice.
8. **The hours of the group and of each game show from three people on,** and rounded, and nobody sees the hours of another person.
9. **The hours of games stay** when someone leaves the stats, because the server keeps them without names
   and can't tell whose they were. The app says so before. They go after a year, like the rest.
   The server keeps one running total for each game and month, and never a row for each person without the name.
10. **A question about a typed quote** ends after 30 days, and nobody can ask the same person more than
    three times a day.
