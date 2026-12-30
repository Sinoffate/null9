# Screens for counters, the channel pet and the recap

**Status:** Proposals for release 0.5.3
([#576](https://github.com/Sinoffate/null9/issues/576)). The project owner agreed to the plans
in [pull request 562](https://github.com/Sinoffate/null9/pull/562), and has not seen these screens
yet. What the screens added to the plans is listed under [beyond the plan](#beyond-the-plan).

The rules from [main screens](main-screens.md) and [game nights](game-night-screens.md) hold here
too. On an older server, none of this is there.

## Counters

For [#582](https://github.com/Sinoffate/null9/issues/582).

![Two counters above the people in a call, with the menu of one open](desktop-counters.png)

- **In a voice channel** the first two stand above the people, below a [timer](game-night-screens.md#timer).
  With more, "All 5" beside them opens the list at the side. Beside a shared screen or cameras there
  is only a button "Counters" above the picture, which opens the same list.
- **A new one** comes from "Add a counter" in the menu "Game night" of a call, in the plus of a text
  channel, or from "New counter" in the list.
- **"Last: Mako"** says who changed it last. It has no time, because the server keeps none.

![The list of counters of a text channel](desktop-counters-panel.png)

- **In a text channel** the button "Counters" stands beside the pins, once there is at least one. The
  list takes the place of a thread, the pins or the people at that side.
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
- **A short sound** tells the person that a hotkey counted, and a lower one that it did not, for
  example without a connection. The sounds never go into the call, and have a switch with the other
  sounds. A press without a connection is not sent later.
- **"Text file for OBS"** writes the file again at every change, and while Null9 runs. It turns into
  "Stop the text file" then. The name of the file has only letters and numbers of the counter's name. If the file
  can't be written, the window says so and why.
- **Removing** asks first, because it can't be undone.

### On a stream

![A counter at the corner of a stream, seen by someone who watches](desktop-counter-stream.png)

- **The person who streams** picks one counter of the voice channel that the stream belongs to, and a
  corner. Everyone who can watch can see that channel, so a counter gives nothing away. For a
  counter of another channel, the menu has no "Show on my stream".
- **The app of each viewer draws it** over the picture. It is not part of the stream, and is gone from the
  picture if the counter is removed.
- **"Hide the counter"** shows when the pointer is over the picture, or by keyboard. It hides it for
  this stream on this device. "Show the counter" then stands with volume and full screen.
- **The person who streams** sees it in their own preview too, with "Take it off" in the menu.
- It has a dark background of its own, so it is readable on any picture. It gets smaller
  with the picture, down to 14 pixels for the text, and is left out below a width of 320.
- **Nothing covers a warning.** Warnings about a stream stand above it, and the counter goes away while
  the picture is stopped or covered.

![In a call, the list, the menu of a counter, and a stream with a counter on Android](android-counters.png)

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

- **It stands on the voice channel's page,** in the free corner at the bottom right, with its name below. It
  has a place of its own and never lies over anything.
- **It gives way to everything else.** Beside a shared screen, a watched stream, cameras, a wheel, or
  if there are fewer than 180 by 200 pixels free, it is not there. It is never in the call panel, in full screen, in
  a stream's own window or in the overlay.
- **It makes no sound** and never sends a notification.

![An empty channel, opened without joining, where the pet sleeps](desktop-pet-empty.png)

- **In an empty channel** it sleeps. Someone sees that with "Open without joining", because a click on a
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
  pets" is in the settings, on the page "Look". Nobody else is told.
- **Not loaded, or no connection:** there is no pet, and no message about it. It is not important
  enough for one.
- **A screen reader** finds a button "Gravel, a pet, awake". Nothing is read out by itself.

![In a call, in an empty channel, adding one, and its card on Android](android-pet.png)

- **On Android** it stands above the buttons if there is room below the people, and goes away with more
  people. The people never get less room because of it.

| From | What |
| --- | --- |
| The server | The name, the kind and the number of game nights, for people who can see the channel, live |
| | Whether this person may change the channel |
| The app | The stage, from that number. Awake or asleep, from who is in the call |
| | Whether pets are hidden, as a [setting shared by a person's devices](https://github.com/Sinoffate/null9/pull/556) |

## Beyond the plan

These points came up while drawing.

1. **A stream shows only counters of its own voice channel.** Otherwise someone could see the name
   and number of a counter from a channel that is closed to them.
2. **"Undo" is kept in memory only,** because the plan allows no history.
3. **Changing a name or typing in a number** takes `manage_messages`, like removing. Everyone else counts one
   by one.
4. **The app doesn't say when the pet grows next.** The number alone is fine, but a countdown would
   push people to come back.
5. **Temporary channels and the away channel have no pet.** The first are gone after a call, and in the
   second nobody plays.
