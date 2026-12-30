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

## Beyond the plan

These points came up while drawing.

1. **A stream shows only counters of its own voice channel.** Otherwise someone could see the name
   and number of a counter from a channel that is closed to them.
2. **"Undo" is kept in memory only,** because the plan allows no history.
3. **Changing a name or typing in a number** takes `manage_messages`, like removing. Everyone else counts one
   by one.
