# Screens for shared costs, signs without color, keys, mods, maps and seasons

**Status:** Proposals ([#939](https://github.com/Sinoffate/null9/issues/939)). The project owner agreed to the
[plan](../plans/mods-maps-and-seasons.md), and has not seen these screens yet. Where things are found comes from
[the map](where-things-go.md). What the screens added is listed under [beyond the plan](#beyond-the-plan).

The first three come first, because their builders wait for them. The rules from [game nights](game-night-screens.md)
hold here too: nobody is put into anything, nothing covers the call's buttons, "Encrypted" or a warning, and what the
server can read, the app says.

## Where to find them

| What | On a computer | On Android |
| --- | --- | --- |
| Shared costs | "Kept here" of a text channel, the tab "Costs". A new one from the plus, "Keep in this channel" | The same |
| Colors of signs | Settings, "Look", inside "Easier reading" | The same |
| Give away a key | The plus of a text channel. Then a card in the channel | The same |
| Same mods? | The card of a ready check, for whoever asked. Also the mods of a game on the shelf | Only the result |
| Pins on a map | The entry of a game on "Games", under "Maps" | The same |
| Seasons | Settings, "Look", below the backdrop | The same |

![The plus in the message box, with what is kept in this channel](desktop-plus-keep.png)

- **"Keep in this channel"** opens a second menu with a task, a counter, a [goal](evenings-and-goals-screens.md#goal-of-the-week)
  and a cost. On a phone it is a sheet.
- **On an older server** the entries are not there.

## Shared costs

For [#943](https://github.com/Sinoffate/null9/issues/943).

![The shared costs of four people, in "Kept here"](desktop-costs.png)

- **The sum of this person** is at the top, with who owes whom. Below it are the costs, newest first.
- **"Kept here" has the tab only for people on a list.** For everyone else, an admin too, there is no tab, no number and no hint.
- **The line at the bottom** says who sees the list, and that whoever runs the server can read it.
- **An entry that isn't right** is struck through, says who said so, and does not count.

![Starting a list](desktop-costs-start.png)

- **Each person is asked,** and joins with their own yes. Costs can be shared only with people who said yes.
- **The window says** that Null9 moves no money.

![Writing down a cost](desktop-costs-write.png)

- **In equal parts at first.** "Not in equal parts…" gives each person a field. The parts must add up, and the window says what is missing.
- **A cent that is left over** goes to whoever paid.

![Asked to join, the notification, waiting, owing, paid back, even, not right, the menus, someone left, leaving, other parts, not saved, no connection, taken off, and on no list](desktop-costs-states.png)

- **"I paid it back…"** can be for a part of the sum. It counts once the other person presses "I got it".
- **The notification** about being asked names the list and the channel, and never an amount. A new cost notifies nobody, and
  nobody is reminded.
- **After someone left,** the others keep one sum called "People who left". It has no name, no day and no reason.

| From | What |
| --- | --- |
| The server | The list, its people and its entries, live, and only for the people on it |
| | Who owes whom, in the smallest unit of the currency, with as few payments as possible |
| | That someone is asked, only for that person |

## Signs without color

For [#940](https://github.com/Sinoffate/null9/issues/940).

![Eleven signs in the colors of the theme, in both new sets, and without color, on dark and on light](desktop-signs-sets.png)

**Every sign has a second shape or a word, for everyone and without a setting.** The colors are a choice on top of that.

| Sign | What it has besides its color |
| --- | --- |
| Talking | A ring and moving bars |
| Waits for you | A number on a round ground |
| Hand up | A filled sign with the place in line |
| Live | The word on a filled sign |
| Muted by a moderator | The microphone on a filled, rounded ground |
| Muted | The same microphone, only as lines |
| Deafened | Headphones with a line through them |
| A warning | A filled triangle, and always words |
| Recording | A dot in a ring, and REC |
| Bad connection | One bar of three, and the word |
| Be right back | A cup and the minutes |
| Teams | A number |
| Lines of a chart | Different strokes, and the name at the end of each |

![The choice on the page "Look"](desktop-signs-settings.png)

- **"Colors of signs"** has four choices: "The theme's colors", "Blue and orange", "Teal and pink" and "Without color".
- **Each says whom it is for,** in plain words: "If you mix up red and green", "If you mix up blue and yellow".
- **It changes signs, and nothing else.** The theme keeps its look, and the choice is not shared with a theme. A server can't change it.

| Set | On dark: talking, warning, calm | On light: talking, warning, calm |
| --- | --- | --- |
| Blue and orange | `#6BB8FF`, `#FFB020`, `#FFFFFF` | `#0B5CAD`, `#9A5200`, `#000000` |
| Teal and pink | `#3FE0C8`, `#FF8A94`, `#FFFFFF` | `#00695C`, `#B3123A`, `#000000` |
| Without color | The color of the text for all three | The color of the text for all three |

"Talking" is also for what is live, what waits for this person, and a raised hand. "Warning" is also for a mute by a moderator,
recording and a bad connection. "Quiet" signs keep the theme's color. Each color still goes through the step that
makes it readable on its ground.

![A call in "Harbor" with "Blue and orange"](desktop-signs-call.png)

![The signs as people with two kinds of color blindness see them](desktop-signs-seen.png)

**How it was checked:** the colors were computed for three kinds of color blindness with the model by Machado and others
(2009), and compared with CIEDE2000, on the page and the channel list of all 17 themes. In both new sets, any two signs are at
least 10.9 apart. The one exception is the list of "Nostalgia", which is neither dark nor light and gives 2.2. There the
signs of a set stand on a ground of `#10191B`, and then are at least 16 apart. The theme's own colors are under 10 on 21 of the 34 grounds
for someone who sees no green, and go down to 0.3 in "Harbor". A test should hold the limit of 10. Nobody who is color-blind has looked
at it yet.

![Today and from now on, without color, in "Nostalgia", on a light theme, teams, a chart, and in another interface](desktop-signs-states.png)

- **It is kept on the device,** and goes along with settings on all devices.

## Give away a spare key

For [#941](https://github.com/Sinoffate/null9/issues/941).

![The card in the channel](desktop-key.png)

- **"I'd like it"** puts a person in, and a second press takes them out. Everyone sees how many are in, and nobody sees who.
- **The card never has the key.** It says what someone agrees to: one private message from the giver if they win.

![Giving away two keys](desktop-key-give.png)

- **Up to 5 keys,** each for another winner. They are covered, and stay on this device until the draw.
- **"I hand it over myself"** is for a gift without a key.
- **The window says** that the server picks the winner.

![The key, as a private message to the winner](desktop-key-won.png)

- **The key is covered here too,** with "Show" and "Copy". Below it stands that the giver's app sent it, because the giver didn't write it by hand.

![In, for the giver, two keys, a gift, over, won, the giver is away, asking the giver, delivered, on its way, nobody entered, the menu, not sent, called off, without the permission, an older app, not saved, and no private messages](desktop-key-states.png)

- **If the winner's device is new, has changed or was not compared,** the giver is asked before anything is sent. "Compare codes" is the
  yellow button, and "Send it anyway" stands beside it.
- **If the key can't be sent,** the giver learns that, and not why. They can draw again or hand it over.
- **Whoever has no private messages on this device yet** is told before they enter, with the way to set them up.
- **On a locked phone** the winner reads "You won something in off-topic", without the game or the key.

| From | What |
| --- | --- |
| The server | The card, when it ends, how many are in, and whether this person is. The names of those who entered go to nobody |
| | Who won, chosen by the server |
| The giver's device | The keys. They go out only as an encrypted private message |

## Same mods?

For [#942](https://github.com/Sinoffate/null9/issues/942).

![A ready check that compares mods](desktop-mods.png)

- **The ready check still starts at once.** Whoever asked has "Compare mods…" on its card while it is open.
- **The result is a list of people,** each compared with whoever asked. The own line is first. What differs comes before what is the same.
- **Four shapes say it, and words too:** a minus for missing, a crossed equals sign for another version, a plus for more, and a tick.

![Whoever asks picks the game](desktop-mods-start.png)

![Looking at the own list before it goes](desktop-mods-list.png)

- **Nobody's list goes before they pressed "Send my list".** The window shows all of it, says who gets it, and from which folder it is.
- **"I'm ready" doesn't wait for it,** and someone with other mods can be ready.

![Starting, being asked, not compared, missing mods, all the same, over, reading, no folder, a broken file, Minecraft, only a version, many differences, on the shelf, without a call, not sent, someone left, and beside a screen](desktop-mods-states.png)

- **"Not compared"** is all that the others read after a no, on a phone, or with an older app.
- **A broken file is skipped.** Only the person themselves sees its name.
- **When the check is over,** the server deletes the lists. The result stays on each screen until it is closed or the call is left.
- **A check that compares mods lasts 5 minutes** instead of 2, because people look at their list first.

| From | What |
| --- | --- |
| The device | Names and versions of the mods of one game, after the person pressed "Send my list" |
| The server | Hands them to the people in the check, and keeps nothing after it |

## Pins on a game's map

For [#944](https://github.com/Sinoffate/null9/issues/944).

![The map of a world with its pins, during a call](desktop-map-pins.png)

- **Each kind has its own sign:** a house for a base, a chest for loot, a triangle for danger, a flag for a plan, and a star for the group's own kinds.
  The pin that is open is yellow, and its words stand above the list.
- **The list beside the map** has every pin. With it, the page works by keyboard and with a screen reader, and without the picture.
- **The kinds above the map** leave the other pins as faint marks. "From anyone" narrows it to one person.

![A new pin](desktop-map-pins-add.png)

- **"Add a pin"** puts one in the middle of what is in view. A right click or a long press puts it there.
- **It can be moved** with the mouse, or with the arrow keys.

![The map on the page of its game](desktop-map-pins-shelf.png)

![Adding a map, without pins, one kind, nothing found, the menus, deleted, a new picture, another shape, full, moved, not saved, no connection, no picture, nothing here, and someone left](desktop-map-pins-states.png)

- **Who sees it and who puts pins on it** are roles of the map. Someone who may not see it finds nothing: no card, no number and no search result.
- **A new picture with the same shape** keeps the pins. With another shape, the person shows two places on both pictures, and
  looks at the result before it is saved.
- **Deleted pins** are in the menu of the map for 30 days.

| From | What |
| --- | --- |
| The server | The maps that this person may see, their pictures and pins, live |
| | Whether this person may put pins, and whether they may edit the shelf |

## Seasons

For [#945](https://github.com/Sinoffate/null9/issues/945).

![A little snow behind the messages](desktop-seasons-snow.png)

- **It falls only behind the messages.** The title, the lists, the call panel, the message box and every window stay plain.
- **It is faint:** 16% of its color at most. On "Null9 dark", text above a flake still has a contrast of 8.9, and quiet text 5.0. On each theme, the app
  lowers the strength until quiet text has at least 4.5 there. Above the picture of a theme, 16% looked like dark
  holes, so there it is 30% at most, with the same rule for text.

![The seasons on the page "Look"](desktop-seasons.png)

- **Each has a switch and two days.** The days are empty at first, and Null9 suggests none. They come back each year.
- **"Try it"** shows one in the preview for 10 seconds.

![Leaves, petals, fireworks, off, without days, two at once, less motion, another interface, and a channel with a background](desktop-seasons-states.png)

- **Two on the same day:** the one with fewer days shows.
- **Fireworks** grow for 2 seconds and fade for 3, and never more than two at once.
- **If the system asks for less motion or more contrast,** the page says why nothing moves. What was chosen is kept.
- **It is kept on the device.** Nothing goes to the server.
- **Where drawing it takes too long,** such as without a graphics card, it stands still, and the page says so.

## On Android

![The plus, the list of costs, writing one down, and asked to join](android-costs.png)

![The colors of signs on a phone](android-signs.png)

![The card, giving away a key, the locked phone, and the key](android-key.png)

![A phone has no mods to send, and still shows the result](android-mods.png)

![The map, the same as a list, and a new pin](android-map-pins.png)

![Snow in a channel, and the seasons on the page "Look"](android-seasons.png)

- **Mods are read only on computers,** because the games and their folders are there. The result shows on a phone too.
- **On a map** a long press adds a pin. "Add a pin" does the same without one. "As a list" is for people who don't use the picture.
- **Seasons** also rest while the phone saves power.
- **During a call,** each page has the call's buttons at the bottom.

## In the other interfaces

Costs, the card of a key and maps open in the normal view or in the chat, as tasks and polls do. An interface keeps its own colors, but the signs beside
names and its warnings follow "Colors of signs". The ready check shows mods wherever it shows itself. Seasons are only in the normal view.

## Beyond the plan

These points came up while drawing. They are proposals by `ux-engineer`, and the owner has not seen them.

1. **Costs:** a cent that is left over goes to whoever paid. A payment can be for a part, and can be taken back until it is confirmed. Whoever wrote or paid
   an entry can change it. Whoever started a list can take people off, and hands that on by leaving.
2. **People who left a list** become one sum without a name, which the person who gets the money can let go.
3. **Signs:** two sets of colors and one without, kept on the device and never part of a theme. "Muted by a moderator" gets a filled ground for everyone.
4. **Keys:** only the number of people who entered is shown. Up to 5 keys at once. The winner's message says that the app sent it.
5. **Someone without private messages can't enter** until they set them up.
6. **Mods:** the comparison is added to a check that already runs, which then lasts 5 minutes. The others don't learn why someone is not compared.
7. **Maps:** everyone who may put pins can change and delete all of them. Only people who may edit the shelf can change the picture, the roles and the name.
8. **Seasons:** of two on the same day, the shorter one shows.
