# Mods, maps, shared costs and seasons

Six more features that the project owner picked from the feature list on 1 January 2027.
The owner agreed to this
plan and its places the same day. **[Seasons](#seasons) are built** and come after 0.5.0. Of
[shared costs](../server-api.md#shared-costs), only the server part is built. **Nothing else is built.** The
[rules for more game nights](more-game-nights.md#rules-for-all-of-them) hold here too.

| Feature | Size | Goes with | Needs first |
| --- | --- | --- | --- |
| [Colors for color-blind eyes](#colors-for-color-blind-eyes) | Small | Every day | Nothing |
| [Give away a spare key](#give-away-a-spare-key) | Medium | Every day | Private messages from 0.5.0 |
| [Same mods?](#same-mods) | Medium | 0.5.2 Home server | The [ready check](https://github.com/Sinoffate/null9/issues/566) |
| [Who paid for what?](#who-paid-for-what) | Medium | 0.5.2 Home server | Nothing |
| [Pins on a game's map](#pins-on-a-games-map) | Medium | 0.5.4 The table | The [page of the game shelf](https://github.com/Sinoffate/null9/issues/705) |
| [Seasons](#seasons) | Small | Make it yours | Nothing |

The idea list called two of these small that are medium here: giving away a key, and who paid for what.

## Where they go

These places are proposals, and `ux-engineer` agreed to them. They follow the [map of the app](../design/where-things-go.md).

| Feature | Place |
| --- | --- |
| Colors for color-blind eyes | Null9 settings, "Look", inside "Easier reading" |
| Give away a spare key | A card in a text channel, made from the plus like a poll |
| Same mods? | A choice in the window of the ready check. The mods of a game on the shelf lead there too |
| Who paid for what? | A tab "Costs" in "Kept here" of a text channel, after "Notes" |
| Pins on a game's map | The entry of the game on the "Games" page |
| Seasons | Null9 settings, "Look", a part of "Backdrop" |

**The plus is full** with its 10 entries. So a task, a counter and a cost go into one group,
"Keep in this channel", and giving away a key takes the place that this frees. It then
has 10 entries again, and the next one needs another group.

## Colors for color-blind eyes

- **Signs get a second difference for everyone,** without a setting. Today someone who muted
  themselves and someone muted by a moderator have the same sign in two colors. Whoever can't tell these
  colors apart has to point at it. The [web's accessibility
  rules](https://www.w3.org/WAI/WCAG22/Understanding/use-of-color.html) ask for more than color too.
- **One pass through the whole app** finds the others, and adds a shape or a word to each: speaking, muted,
  warnings, live, teams and charts.
- **A choice of colors for signs:** the usual ones, one set for people who mix up red and green, one for blue and
  yellow, and one that works without any color.
- **It belongs to the person, not to a theme.** It changes only the signs, so every theme keeps its look.
- **A check in the tests** works out how each set looks with each kind of color blindness, and fails if two signs
  come too close.
- **Left out:** changing the colors of streams and pictures, and testing anyone's eyes.

## Give away a spare key

- **What it does:** someone offers a game key in a text channel, with the name of the game and an end time. People enter
  with one press, and Null9 draws a winner.
- **The server never gets the key.** It stays on the giver's device. After the draw, the giver's app sends it to the
  winner as a private message, which the server can't read.
- **It goes by itself only to a device that the giver's app has verified.** If the winner's device is new, changed or not
  verified, the app asks the giver first. The giver always sees who won.
- **The key is deleted from the giver's device** once the winner's device says that it has it. If nobody wins or it is
  called off, it stays with the giver.
- **If the giver is offline** at the end, the winner reads that the key comes when the giver is back.
- **The card in the channel** shows who gave the key and who got it, never the key itself.
- **Before entering,** the app says that the giver may send one private message to whoever wins.
- **The server draws** from the people who entered and can still see the channel. The giver can't enter. The app says that
  the server picks the winner and passes the key on, so whoever runs it could name a friend.
- **If a key is used up or nobody entered,** the giver can draw again or end it. Null9 can't check whether a key works.
- **Up to 5 keys at once,** each for another winner.
- **Always free.** Entering costs nothing, also no points from predictions.
- **For a gift without a key,** such as one in Steam, the giver picks "I hand it over myself".
- **Left out:** public giveaways outside the server, rules for who may enter, and trading.

`security-engineer` [agreed to this design](https://github.com/Sinoffate/null9/pull/946), and its conditions are in the
points above.

## Same mods?

- **What it does:** whoever starts a ready check can also choose "Compare mods", and the game. Each person who says yes sends their list. Then
  everyone sees who is missing what, and who has another version.
- **Compared with one person:** whoever started it. So the answer is always "you are missing these two", and never a large
  table.
- **Nothing is sent by itself.** The person sees the list before it goes, and can say no. Then they count as "not
  compared".
- **What the app reads:** only the folder of mods for that one game, on a computer. It reads names and versions, and never runs or
  changes anything. The list is gone after the check, and nobody outside of it gets it.
- **Such a check lasts 5 minutes** instead of 2, so that people can look at their list first.
- **Files of mods are strangers' files.** The app opens archives only in memory, with limits on size, number and
  depth, as for [shared saves](saves-looks-and-extensions.md#shared-save-games). It cleans every name, and skips a file that is broken.
- **First games:** Minecraft, Factorio, Valheim and Terraria. Each keeps its mods in its own way, so each is its own piece of
  work. For other games from Steam, it compares only the version of the game.
- **Some differences don't matter.** Minecraft mods can say that they are [only for one's own
  game](https://wiki.fabricmc.net/documentation:fabric_mod_json_spec). Those are left out.
- **Factorio can [fetch a server's mods by itself](https://wiki.factorio.com/Mods).** There it mostly saves a
  surprise before the evening.
- **It is no protection against cheating.** It shows what each person's app says.
- **Left out:** installing mods, sending them to others, and comparing their settings.

## Who paid for what?

- **What it does:** a list for shared costs, such as a game server or pizza. Someone writes what it was, how much, who
  paid and who shares it. Null9 adds up who owes whom, with as few payments as possible.
- **It never touches money.** There are no payments, no bank details and no links to pay.
- **A list has its own people.** Only they see it. Nothing in the channel tells the others that there is one, and amounts
  are in no log. Everyone joins
  with their own yes, so nobody can be given a debt without knowing of it.
- **"This is not right"** is there for everyone on an entry. Then it doesn't count until it is changed or
  the person takes that back.
- **"Paid back"** counts once the person who got the money says so.
- **Each month:** a cost can repeat, which suits a rented server.
- **One currency for each list.** Amounts are kept in the smallest unit, such as cents, so nothing gets lost by rounding.
- **Nobody is reminded or shown as late.** The sums are there for whoever opens the list.
- **If someone leaves or deletes their account,** their name goes. What was open stays as one sum without a name, so that the sums of the
  others remain right. Each of them can let their own sum go, also someone who owes it.
- **Whoever runs the server can read it,** and the app says so.
- **Left out:** exchange rates, pictures of receipts, and exports for taxes.

## Pins on a game's map

- **What it does:** people upload a picture of their world's map, and put pins on it with a kind and a few words: base, loot, danger,
  plan, or their own. Everyone who has it open sees changes at once.
- **Who sees and who writes:** roles, chosen for each map, as for a campaign journal. Writing takes no permission to edit
  the shelf, because that one also shows passwords.
- **A new picture of the same world** can replace the old one, and the pins stay where they are. If its shape differs, the
  app asks to set two points again.
- **Filters** by kind and by person, and a search.
- **Limits:** 5 maps for each game, 300 pins on a map, and the server's limit for files.
- **Pins that were deleted** can be brought back for 30 days. When someone deletes their account, their pins stay without the name.
- **How it differs from a whiteboard:** a board is for one evening in a call, and everyone draws on it. A map stays, and its pins can be
  searched.
- **On Android** people can look, and add a pin with a long press.
- **Left out:** reading the map or positions from the game, drawing on it, and maps that we ship.

## Seasons

- **What it does:** a little snow, autumn leaves, petals or fireworks, drawn behind the messages, on the days that the
  person chose.
- **Off at first,** and each person's own choice. No server can turn it on for others. We suggest no holidays, because they
  differ around the world.
- **It is never in the way.** Text, buttons, signs and warnings are above it, and nothing waits for it.
- **It rests** while Null9 is not in front, while a game runs, and while one shares a screen. It is off for
  people who want less motion or more contrast.
- **Fireworks never flash.** They grow and fade slowly, far below [three flashes a
  second](https://www.w3.org/WAI/WCAG22/Understanding/three-flashes-or-below-threshold.html).
- **It has to be cheap.** The pull request measures the processor with and without it. A computer without a working
  graphics card draws the whole window with its processor, so there it stands still by itself: it does so when
  drawing one picture takes more than 20 milliseconds, and tries again after 10 minutes.
- **Null9 looks for no games because of it.** It knows of one only if the person turned on showing games or settings for
  each game. Any other game in front of Null9 makes it rest too, because Null9 is then not in front.
- **Only in the normal view at first.** Other interfaces draw their own worlds.
- **Left out:** sounds, pictures of one's own, and seasons that come by themselves.

## Order

| Task | Owner | Needs |
| --- | --- | --- |
| [#939](https://github.com/Sinoffate/null9/issues/939) Design the screens | `ux-engineer` | Nothing |
| [#940](https://github.com/Sinoffate/null9/issues/940) Tell signs apart without color | `software-engineer` | #939 for the sets of colors |
| [#941](https://github.com/Sinoffate/null9/issues/941) Give away a spare key | `software-engineer` | Private messages, #939 |
| [#942](https://github.com/Sinoffate/null9/issues/942) Compare mods | `software-engineer` | The ready check, #939. Reading the lists can start now |
| [#943](https://github.com/Sinoffate/null9/issues/943) Shared costs | `software-engineer` | #939 for the app part |
| [#944](https://github.com/Sinoffate/null9/issues/944) Pins on a map | `software-engineer` | The game shelf and its page, #939 |
| [#945](https://github.com/Sinoffate/null9/issues/945) Seasons | `software-engineer` | #939 |

`ux-engineer` draws all six first. What can start before that stands in the issues.

## Not known yet

- **Nothing was tried.** How each game names its mods needs a look at real folders, also of mod managers that keep them
  elsewhere.
- **Whether the version that Steam gives** is enough to tell that two people can't play together.
