# Screens for counters, the channel pet and the recap

**Status:** Proposals for release 0.5.3
([#576](https://github.com/Sinoffate/null9/issues/576)). The project owner agreed to the plans
in [pull request 562](https://github.com/Sinoffate/null9/pull/562), and has not seen these screens
yet. What the screens added to the plans is listed under [beyond the plan](#beyond-the-plan).

The rules from [main screens](main-screens.md) and [game nights](game-night-screens.md) hold here
too. On an older server, none of this is there.

## Counters

For [#582](https://github.com/Sinoffate/null9/issues/582).

![Counters in the row of signs of a call, with one opened and its menu](desktop-counters.png)

- **In a voice channel** counters stand in the one row of signs above the people, after the
  [timer](game-night-screens.md#timer) and in the order in which they were added. Plus is right
  there. A press on the name opens the rest: minus, who changed it last, "Undo" and the menu.
- **What doesn't fit** in the row is behind "2 more", which opens a list. The row never gets a second
  line.
- **A new one** comes from "Counter" in "Activities" (the menu that was called "Game night"), from
  "Add a counter" in the plus of a text channel, or from "New counter" in the list.
- **"Last: Mako"** says who changed it last. It has no time, because the server keeps none.

![A crowded call: a shared screen, a timer, counters and two more signs](desktop-counters-crowded.png)

- **Beside a shared screen or cameras** the row stays as it is, above the picture and never on it.

![The list of counters of a text channel, in the panel for what is kept there](desktop-counters-panel.png)

- **In a text channel** they are the tab "Counters" in the panel "Kept here", beside pins, files and
  tasks. The tab is there once the channel has a counter. A voice channel has the same panel.
- **At most 20 in a channel.** "New counter" is disabled then, and says why.
- They stay in the order in which they were added, so that a button never moves under a finger.

### Counting

- **Plus and minus** send "one more" or "one less", never a number. So two people who press at once
  both count. The number changes when the server answers.
- **From 0 to 999,999.** A name has 1 to 40 characters and may take two lines.
- **"Undo"** takes back the last change, also a number that was typed in. It is there for the person who made
  that change, until someone else counts. Right after adding a counter, it removes the counter.
- **What "Undo" needs** stays in the server's memory only. After a restart it is not offered.
- **Holding the button** does not repeat. The number can be typed in instead.
- A screen reader says "Deaths, 47, last changed by Mako", and after an own press only the new
  number. What others count is not read out.

![After an own press, someone else, without the permission, at zero, without a connection, an undo that came too late, and no counters](desktop-counter-states.png)

| Who | What they can do |
| --- | --- |
| May see the channel | See the counters, and put one in a text file for OBS |
| May write there, and is not in a timeout | Also add a counter, count, and use hotkeys |
| Has `manage_messages` | Also change a name or type in a number, and remove a counter |

- What someone may not do is not in the menu.
- **In slow mode,** counting is not slowed down. The server limits how fast one person can press.

### The windows of a counter

![Adding, hotkeys, a stream, OBS, changing and removing](desktop-counter-windows.png)

- **Hotkeys** belong to one person on one device. None is set at first. A key that Null9 already uses
  is refused, with what it does. They work while Null9 is connected, also outside the call.
- **In the settings,** the page "Hotkeys" lists the counters that have a key under "Your counters", and can
  clear it there. So nobody keeps a key for a counter that they can't see any more.
- **On a Wayland desktop** they work only during a call, and the window says so. The desktop has to be
  asked for all of Null9's keys at once. Outside a call that would keep the key for talking from every other app.
  Someone who set a key for screenshots has accepted that, so their counter keys work outside a call too.
- **A short sound** tells the person that a hotkey counted, and a lower one that it did not, for
  example without a connection. The sounds never go into the call, and have a switch with the other
  sounds. A press without a connection is not sent later.
- **"Text file for OBS"** writes the file again at every change, while Null9 runs. It goes on after Null9
  restarts, until "Stop the text file", which takes the entry's place in the menu. The file is named after the
  counter, with only its letters and numbers and never with an invite, and keeps that name if the counter is renamed, so
  that OBS still finds it. If the file can't be written, the window says so and why.
- **Removing** asks first, because it can't be undone. Everyone's hotkeys for it go with it, as soon as their Null9 hears of it.
- **In streamer mode** an invite or the server's address in a name is hidden, as in messages. That also
  holds for what the text file says, and for the corner of a stream. The window to change a counter shows
  the name after "Show anyway".

### On a stream

![A counter at the corner of a stream, seen by someone who watches](desktop-counter-stream.png)

- **The person who streams** picks one counter of the voice channel that the stream belongs to, and a
  corner, from the counter's menu. Picking it in the window for sharing is not built yet. A run timer stands at the same corner, below it. Everyone who can watch can see that channel, so a counter gives nothing away. For a
  counter of another channel, the menu has no "Show on my stream".
- **The app of each viewer draws it** over the picture. It is not part of the stream, and is gone from the
  picture if the counter is removed.
- **"Hide the counter"** shows when the pointer is over the picture, or by keyboard. It hides it for
  this stream on this device. "Show the counter" is then in "More" below the picture.
- **The person who streams** sees it in their own preview too, with "Take it off" in the menu. If they hide it
  there, a button beside the preview shows it again.
- **At a top corner** it stands 56 pixels lower, so that it never lies under the buttons there.
- It has a dark background of its own, so it is readable on any picture. It gets smaller
  with the picture, down to 14 pixels for the text, and is left out below a width of 320.
- **Nothing covers a warning.** Warnings about a stream stand above it, and the counter goes away while
  the picture is stopped or covered.

![In a call, the list, one counter opened, and a stream with a counter on Android](android-counters.png)

- **During a call** what opens ends above the call panel, so mute, deafen and leave are always free.
- **On Android** there are no hotkeys and no text file. Hiding the counter of a stream is a switch
  below the picture, because a phone has no pointer.

| From | What |
| --- | --- |
| The server | The counters of a channel in a fixed order, live: name, number and who changed it last |
| | "One more", "one less", "undo", and for `manage_messages` a new name or number, and removing |
| | Whether an undo is still possible, and a refusal with its reason |
| | Which counter a stream shows, and at which corner. It ends with the stream |
| The app | The hotkeys, the text file, and what a viewer hid |

## The channel pet

For [#584](https://github.com/Sinoffate/null9/issues/584).

![A pet looks up in a call, in the free corner beside the people](desktop-pet.png)

- **In a call it stands on the voice channel's page,** in the free corner at the bottom right, with its name below. It
  has a place of its own and never lies over anything.
- **It gives way to everything else.** Beside a shared screen, a watched stream, cameras, a wheel, or
  if there are fewer than 180 by 200 pixels free, it is not there. It is never in the call panel, in full screen, in
  a stream's own window or in the overlay.
- **It makes no sound** and never sends a notification.

![An empty channel, opened without joining, where the pet sleeps](desktop-pet-empty.png)

- **In an empty channel** it sleeps in the middle of the page, above "Join call". Someone sees that with "Open without joining", because a click on a
  voice channel joins it.

### Kinds and growing

![Pebble, Moth and Newt in five sizes](desktop-pet-kinds.png)

| Kind | In the app | What grows |
| --- | --- | --- |
| `pebble` | Pebble | Moss, a sprout, flowers, and at last a small tree and a mushroom |
| `moth` | Moth | The wings, their pattern, and more feathers on the feelers |
| `newt` | Newt | The gills, a fin along the tail, a crest, and golden tips |

| Stage | From this many game nights |
| --- | --- |
| 1 | 0 |
| 2 | 3 |
| 3 | 10 |
| 4 | 25 |
| 5 | 50 |

- **It never shrinks,** and nothing happens if nobody comes for a year.
- **The app never says how many are missing** until it grows. That would be a reason to open the app
  for the number.
- **A kind that the app doesn't know,** from a newer server, is drawn as Pebble. The card then has only
  the name and the number.

### What it does

![Awake, looking up and asleep, for each kind](desktop-pet-poses.png)

| When | What it does |
| --- | --- |
| People are in the channel | Is awake. It blinks every 4 to 8 seconds, and breathes: 2% taller and back in 4 seconds |
| Someone arrives | Looks up for 2 seconds. Several people at once are one look |
| It is pressed | Looks up, only on that person's screen, and its card opens |
| Someone leaves | Nothing |
| The last person leaves | Falls asleep. Asleep, it only breathes, once in 6 seconds |
| A game night is counted | Looks up, and says so beside it for 10 seconds |

- **It never looks hungry, ill or sad,** and there is no drawing in which it does. Nobody is missed, and nobody
  is told that they were away.
- **It doesn't follow who talks,** so it can't be taken for a sign that someone is heard.
- **Standing still:** people who want less motion see the same three drawings without blinking,
  breathing or fading between them. This is by the setting of the system or of Null9.
- **At rest while Null9 is not in front,** or its page is not in sight. No timer runs then. The app
  already does this for [other interfaces](main-screens.md#other-interfaces), in
  `app/lib/interfaces/scene_motion.dart`.
- **The drawings** are in [`pets/`](pets/), one for each kind, stage and pose, such as
  [`pebble-4-up.svg`](pets/pebble-4-up.svg). They have only plain shapes, so the app can draw them
  itself and needs no new package. The ground is at the same height in all of them. We drew them for
  Null9.

### Adding one, and its card

![Adding a pet to a voice channel](desktop-pet-add.png)

- **"Add a pet"** is in the settings of the voice channel, for someone who may change that channel. There
  is none at first, and one for each channel.
- **The name** has 1 to 30 characters. "Add it" waits for one.
- **Temporary channels** and the away channel don't have one. If a call is split into teams, the pet
  stays in the channel that was split.

![The card for different people, a new pet, a counted game night, taking it away, and hiding](desktop-pet-states.png)

- **The card** has the name, the kind and the number of game nights. "Rename" and "Take it away" are there
  only for someone who may change the channel. The kind can't be changed.
- **"Hide pets for me"** hides them in all channels of all servers, on all of the person's devices. "Show
  pets" is in the settings, on the page "Look", beside the switches for what else others may show. Nobody else is told.
- **Not loaded, or no connection:** there is no pet, and no message about it. It is not important
  enough for one.
- **A screen reader** finds a button "Gravel, a pet, awake". Nothing is read out by itself.

![In a call, in an empty channel, adding one, and its card on Android](android-pet.png)

- **Its card** ends above the call panel, so mute, deafen and leave stay free.
- **On Android** it stands above the buttons if there is room below the people, and goes away with more
  people. The people never get less room because of it.

| From | What |
| --- | --- |
| The server | The name, the kind and the number of game nights, for people who can see the channel, live |
| | Whether this person may change the channel |
| The app | The stage, from that number. Awake or asleep, from who is in the call |
| | Whether pets are hidden, as a [setting shared by a person's devices](https://github.com/Sinoffate/null9/pull/556) |

## Game night recap

It has no issue for building yet, because it needs the [events](https://github.com/Sinoffate/null9/issues/552), the
[photo wall](https://github.com/Sinoffate/null9/issues/577) and the
[quote book](https://github.com/Sinoffate/null9/issues/579) first.

![A recap in a channel, on the morning after](desktop-recap.png)

- **It comes at 9:00 by the server's clock,** in the channel in which people were told about the event. It is one
  message, and a normal one for [notifications](main-screens.md): no mention, no sound of its own.
- **What it shows,** from the start of the event until the recap comes: the games, who was there, pictures and
  clips that someone put on the photo wall, and quotes that someone saved. So a picture
  that was only posted in a chat never turns up by surprise.
- **At most 6 pictures** in the order of the evening, and one quote. "Show more" leads to the wall or the
  quote book, and is there only if this person can see more.
- **Clips** are files to download, as on the wall.
- **"And others"** always follows the names. If it were missing, everyone would know that nobody else
  was there.
- **Nothing to show for anyone:** no recap comes. **Nothing that one person may see:** for them there is
  no message at all, no gap and no unread sign. A card with only a title would say that something is
  hidden.
- **Someone who can't see the event's voice channel** gets no recap either, by the rule for
  [events](game-night-screens.md#events).

![Less to see, no names, only a quote, the menu, a picture, the settings, and planning an event](desktop-recap-states.png)

- **"Include me in recaps"** is one switch for all of a person's servers, off at first. It covers the name, and the
  game if the person also [shows which one they play](../security-model.md#which-game-someone-plays).
  Turning it off takes the name out of earlier recaps too.
- **The offer in a recap** is seen only by someone who said "I'm coming". The server doesn't know whether
  they came. "Include me" opens the switch with its text, and changes nothing by itself. Closing it ends the offer for good.
- **Taking something out** works at once, for everyone, without a question and without a sign that
  something was there:
  - one's own name, and a quote of oneself
  - one's own picture, which stays in its channel
  - a picture by someone else, with "It shows me. Take it out". Everyone who sees it has this button, and
    the app does not ask for proof. The person who posted it is told that it was taken out, and not by
    whom. The message and the wall stay as they are.
- **Deleting** a picture, a quote or its message takes it out too. A moderator can delete the whole recap
  like any message.
- **"Make a recap the next morning"** stands in the window for planning an event, and is on at first. It can
  be changed until the recap comes. An event that was called off has none.
- **A closed channel:** what someone can't open is left out by the server, with no gap and no
  number. This also holds for the search and for notifications, which have only the title.
- A picture that can't be loaded shows an empty frame with "Try again".
- A screen reader reads the card in order, and each picture as "Picture by Tess, 22:14".

### Which game someone played

Today the server [never stores](../security-model.md#which-game-someone-plays) which game someone
plays. A recap changes that. `security-engineer` agreed on 2026-12-30, with the conditions below. The security
model and the table in [children's privacy](../childrens-privacy.md) have to say so when it is built.

- **A game is in the recap only if at least three people** who want to be in recaps showed it during the event.
- **The recap has the game's name and never who played it.** Until the recap is made, the server keeps
  in memory which of these people showed which game. Then it forgets that. A restart in between
  loses the games.
- **Who was there** is stored from the event on, and only for people with the switch on.
- **How long:** the recap is a message, and its names and games stay until it is deleted, by a
  moderator or together with its channel. Deleting an account or leaving the server takes the name out.
- **If fewer than three names are left,** the games are taken out as well.
- **Turning off "show which game"** stops it for the next recaps. It changes no earlier one, because
  the server no longer knows whose game it was.
- **The switch says this** before someone turns it on, in short: the name, the game, that it doesn't say whose it was, and that the server keeps the
  recap until it is deleted.

![A recap, a picture, the menu and the settings on Android](android-recap.png)

| From | What |
| --- | --- |
| The server | A message with the title, the date and what this person may see of it, live |
| | Names only of people who have the switch on, and games as [above](#which-game-someone-played) |
| | Whether this person said "I'm coming", for the offer |
| | Taking out a name, a quote or a picture, and telling the person who posted it |
| | A line of text for older apps |

## In the other interfaces

Counters and recaps open in the normal view, with the usual way back. The command line gets
`/counters`, and `/count Deaths` adds one. The pet is only in the normal view at first, because the
[drawn interfaces](main-screens.md#other-interfaces) have creatures and scenes of their own.

## Beyond the plan

These points came up while drawing. `planner` agreed to the first eight on 2026-12-30. `security-engineer`
agreed to the ninth on the same day, with conditions.

1. **A stream shows only counters of its own voice channel.** Otherwise someone could see the name
   and number of a counter from a channel that is closed to them.
2. **"Undo" is kept in memory only,** because the plan allows no history.
3. **Changing a name or typing in a number** takes `manage_messages`, like removing. Everyone else counts one
   by one.
4. **The app doesn't say when the pet grows next.** The number alone is fine, but a countdown would
   push people to come back.
5. **Temporary channels and the away channel have no pet.** The first are gone after a call, and in the
   second nobody plays.
6. **A recap takes only pictures and clips from the photo wall and quotes from the quote book,** not
   everything that was posted that evening.
7. **Anyone can take out a picture that shows them,** without proof. The worst that can happen is a
   recap with one picture less.
8. **"And others" always stands there,** also when it is not true. It gives nothing away then.
9. **A recap stores which games were played,** which the server does not do today. The conditions are under
   [which game someone played](#which-game-someone-played).
