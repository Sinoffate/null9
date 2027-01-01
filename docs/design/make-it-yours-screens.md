# Screens to make Null9 yours

**Status:** Proposals for the group "Make it yours"
([#574](https://github.com/Sinoffate/null9/issues/574)). What each part does comes from
[two](../plans/more-game-nights.md#make-it-yours) [plans](../plans/saves-looks-and-extensions.md)
that the project owner agreed to. The owner has not seen these drawings yet. What they add to the
plans is listed under [beyond the plans](#beyond-the-plans).

The rules from [main screens](main-screens.md) hold here too.

## Rules for these screens

- **What someone chooses for themselves** never makes it harder for others to read, to see who talks,
  or to see a warning.
- **Everything can be undone** in the place where it was changed.
- **Nothing is sold, counted or unlocked,** and nothing asks people to change their look.
- **On an older server,** the parts that need the server are not there, and one line says why.

## Where to find them

The settings get four headings, because they have more pages than fit in one row.

| What | Page | Heading |
| --- | --- | --- |
| Name effect, frame, banner | Profile | You |
| Sound packs | Voice and sound | Talking |
| Settings for each game | Games, which was "Activity" | Playing and streaming |
| Themes for day and night, arranging the app, what others may show you | Look | The app |

![The page "Look", with the four headings at the side](desktop-look-page.png)

- **"What others may show you"** has one switch for each kind of thing: name effects and frames,
  banners, and later backgrounds and pets of channels. Turning one off tells nobody.

## Name effects, frames and banners

For [#595](https://github.com/Sinoffate/null9/issues/595).

![The page "Profile"](desktop-looks.png)

- **Choosing changes only the preview.** "Save" sends all of it at once. The server allows 10 changes,
  then one a minute, and trying things out should not use them up.
- **The preview** shows the profile, and a small row on dark and on light.

![All effects and frames, on dark and on light](looks-list.png)

| Effect | On dark | On light |
| --- | --- | --- |
| Sky | `#8fd0ff` | `#1b6396` |
| Violet | `#c3b0ff` | `#6a48b8` |
| Rose | `#ffb3d1` | `#a8336a` |
| Sand | `#dccbac` | `#75592c` |
| Ocean | `#7fe0e6` to `#a3c0ff` | `#0f6c72` to `#2b59a8` |
| Dusk | `#a9b8ff` to `#f0b0e4` | `#4650a8` to `#93307f` |
| Orchid | `#f3a9ea` to `#ffd3e2` | `#8d2f86` to `#a8336a` |
| Frost | `#f4fbff` to `#9fdcf2` | `#3a5866` to `#17688f` |

- **Contrast:** at least 4.5 to 1 on the message page, panels, the channel list and a chosen row in
  "Null9 dark", and on the message page and panels in "Daylight", at every point of a gradient. In other themes, each end
  goes through the same correction as the color of a role.
- **Which color a name has:** that of a role, then the effect, then plain text.
- **No yellow and no coral.** Yellow means talking and mentions, coral means warnings and "Leave".
- **Nothing moves,** also not on the profile.

| Frame | On dark | On light |
| --- | --- | --- |
| Ring | `#8fd0ff` | `#1b6396` |
| Double | `#c3b0ff` | `#6a48b8` |
| Dots | `#dccbac` | `#75592c` |
| Waves | `#7fe0e6` | `#0f6c72` |
| Leaves | `#a6d99a` | `#2f6d35` |
| Petals | `#ffb3d1` | `#a8336a` |
| Stars | `#cfd8ff` | `#4650a8` |
| Pixels | `#f3a9ea` | `#8d2f86` |

- **A frame takes no extra room.** It lies in the space that the picture has today, and the picture
  shrinks to four fifths. So no row gets higher when someone chooses one.
- **From 32 pixels up.** Smaller pictures, as in the channel list, have no frame, because nobody could
  tell what it is.

![Names and frames in a call, beside the signs for a raised hand, a break and muted](desktop-looks-call.png)

- **Signs keep their place.** The ring for talking goes around the frame. The sign for a status covers
  its corner. Signs beside a name stand at the end of the row, in their usual color.

![A profile with a banner](desktop-looks-profile.png)

- **The banner** is three times as wide as high, and is kept as 1200 by 400. Text never stands on it. "Close" has a
  solid background there.
- **A screen reader** reads the name and nothing about how it looks.

![No banner yet, choosing a part, refused, too many changes, a role with a color, turned off, and older servers](desktop-looks-states.png)

- **"Turn off their banner"** is in the menu of a person under "Moderate", for people with that permission.
  It holds for the next banner too. The person gets one notification and reads it on their page.
- **Names and pictures are plain** where codes are compared, in warnings, in the log of the server,
  and for a reader who turned effects off or whose system asks for more contrast.

![Choosing, the banner, a profile and a call on Android](android-looks.png)

| From | What |
| --- | --- |
| The server | The effect, the frame and the banner of each person, and whether the banner is off on this server |
| | How long to wait after too many changes. The banner counts as one, the effect and the frame together as another |
| | Whether this person may turn off banners |

## Sound packs

For [#588](https://github.com/Sinoffate/null9/issues/588).

![The sounds of the app, with a pack in use](desktop-packs-settings.png)

- **One section for all eight sounds.** Today they stand in two places. The pack in use is above them, and
  each row says where its sound comes from.
- **A single sound can still be changed.** The pack is then called "Glass workshop, changed by you".

![A sound pack in a channel](desktop-packs-chat.png)

![Listening to a pack before using it](desktop-packs-listen.png)

- **Every way leads through this window:** a chat, the list of a server, and a file. "Use these sounds" is
  only here. A pack could swap the sounds for muting and unmuting, so it asks people to listen to
  those first.
- **"Play all"** goes through them in order and marks the one that plays. Nothing plays by itself.
- **Sounds that the pack leaves out** say "Original".

![The packs on a server](desktop-packs-server.png)

![Sharing the sounds in use](desktop-packs-share.png)

- **Only sounds that differ** from the original ones are in it. The names of the person's files are not.
- **Never in a pack:** the sound that says someone records, the one for a whisper, and the personal join
  sounds.

![Loading, refused, undo, sounds that are alike, too quiet, too long, limits and older servers](desktop-packs-states.png)

- **The permissions for themes** count for packs too. Their names become "Share themes and sound packs"
  and "Take out themes and sound packs".
- **On Android** the card says that these sounds don't play on phones. It is drawn beside the
  [themes](#themes-for-day-and-night).

| From | What |
| --- | --- |
| The server | The packs with name, size, number of sounds and who shared them, and whether this person may share or take out |
| The app | Which sounds are alike, which one was made quieter, and why a pack can't be shared |

## Themes for day and night

For [#586](https://github.com/Sinoffate/null9/issues/586).

![One theme for the day and one for the night](desktop-daynight.png)

- **A press on "Day" or "Night"** says which of the two the list, the colors and the backdrop below change.
  The preview shows that one. The app itself keeps the theme of now.
- **At the change, the colors, the backdrop and the corners change.** The side of the channel list, the
  spacing and the text size come from the theme for the day in both halves. Otherwise things would
  jump to another place in the evening.

![Off, just on, a system that says nothing, equal times, typing, and themes from others](desktop-daynight-states.png)

- **It waits** until 3 seconds after the last key, and until no menu or window is open and nothing is
  dragged. No message says that it changed.
- **Turning it on** gives the ready-made theme in the other place the layout of the theme in use.
  Turning it off brings back the one theme from before, and the two are kept for the next time.
- **Front page and Power lines** hide their own button for day and night while this is on.

![A sound pack, and themes for day and night on Android](android-packs-daynight.png)

| From | What |
| --- | --- |
| The system | Whether it is light or dark, or that it does not say |
| The app | Which half of the day counts now |

## Settings for each game

For [#591](https://github.com/Sinoffate/null9/issues/591).

![The page "Games"](desktop-games.png)

- **Two switches that don't know of each other.** The upper one shows others which game someone plays. The
  lower one tells nobody.
- **While the upper one is on,** its games stand below it, with the switch "All games" above them. The
  settings for each game follow after that list.

![The settings for one game](desktop-games-edit.png)

- **Everything is "As always" at first.** Only what differs is kept, so a later change on "Voice and
  sound" still counts for the rest.

![Off, empty, adding a game, being muted, held keys, a key in use, Wayland, and changes by hand](desktop-games-states.png)

- **The microphone never opens by a switch.** The window for a game says beforehand that the person will be
  muted. Afterwards the call panel says why, until they unmute. The usual sound for muting plays, and
  nothing covers the game.
- **This line stands where "You are muted" does,** so "Encrypted" and the buttons keep their place.
- **A change by hand on "Voice and sound"** counts at once and stays after the game, because it is the
  person's usual setting.
- **"People"** is one volume for everyone. It scales the volume that each person already has.
- **On Android** there is none of this, because Null9 can't see there which game runs.

| From | What |
| --- | --- |
| The app | Which game with settings runs now, and whether a switch waits or was refused, with the reason |
| | Whether this desktop lets keys switch by themselves |

## Arranging the app

For the editor that follows [#593](https://github.com/Sinoffate/null9/issues/593).

![Arranging the app by dragging](desktop-own-layout.png)

- **Five parts:** channels, messages, people, streams and call controls. They go into up to three
  columns, above or below each other. The call controls can also be a row along the bottom.
- **The call goes on.** All of its controls stay, are not dimmed and work as always, so someone can still
  turn off the camera or stop sharing. The other parts rest until "Done".
- **"Hidden"** at the bottom holds what is hidden, one press from coming back.

![Moving a part without dragging](desktop-own-layout-menu.png)

- **Without dragging:** each part has a menu with every move. The arrow keys do the same for the part that has the
  focus. A screen reader then says where it is, for example "Streams, right column, 1 of 2".

![Choosing the lines above the channels](desktop-own-layout-lines.png)

- **The menu of "Channels"** also has "Lines above the channels…". A hidden line is still in "Search". The
  parts "Moderation" and "Direct messages" can't be hidden, because they say what waits for the
  person.

![The app afterwards, with a stream in the middle](desktop-own-layout-done.png)

- **The top bar** and its places never change.
- **The Tab key and screen readers** go through the parts from left to right and from top to bottom, as they
  stand now.

![A small window, what can't be hidden, hidden parts, sharing, and refused files](desktop-own-layout-states.png)

- **Messages and call controls can't be hidden.** A file without a place for them is refused, and so is one
  that names a part this version doesn't know. Nothing of a refused file is used.
- **Warnings, questions, the sign for a recording and the sign that viewers hear the microphone** are not
  parts. They stand where they always do, above every arrangement.
- **In a window that is too small,** the normal arrangement takes over.

![The order of the first page, and a shared arrangement on Android](android-own-layout.png)

- **On Android** people change the order on the first page and hide lines. A phone shows one page at a
  time, so arrangements from computers don't fit there.

## Beyond the plans

These choices are ours. The project owner may want them otherwise.

- Eight effects and eight frames, and none of them moves, although the plan would allow it on the
  profile.
- Frames only from 32 pixels up.
- A pack can only be used from the window where people can listen to it.
- The side of the channel list, the spacing and the text size stay the same by day and night.
- Two ready-made arrangements, "Stream in the middle" and "Mostly messages".
- "Moderation" and "Direct messages" can't be hidden.
- On Android people can also hide the lines above the channels. The plan has only the order of pages in
  the first version, so that part can come later.

## In the other interfaces

They open these pages in the normal view. Name effects count there only where an interface shows names in
the person's own theme, as the command line and the edge bar do. The others keep their own lettering, and
none of them draws frames. Arrangements count only in the normal view.
