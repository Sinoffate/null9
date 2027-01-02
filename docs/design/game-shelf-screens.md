# Screens for the game shelf and shared saves

**Status:** Proposals for release 0.5.2
([#572](https://github.com/Sinoffate/null9/issues/572)). The project owner has not seen them
yet, but agreed to what each part does: the [game shelf](../plans/more-game-nights.md#game-shelf) and
[shared save games](../plans/saves-looks-and-extensions.md#shared-save-games). What the
screens added is listed under [beyond the plan](#beyond-the-plan).

The game shelf is built in the app, behind the switch for what comes after 0.5.0
([#705](https://github.com/Sinoffate/null9/issues/705)). It differs from the drawings in this:

- **"Servers", the linked server, "Ask for players" and "Post updates"** are not there yet. Each comes with its own
  feature. "Game shelf" stands alone until a server has games in common too.
- **"Keep theirs"** keeps the other text on the device of the person who wrote it, and it comes back when they edit
  the section again. Only what was saved is under "Earlier versions", so that nobody's name stands under words that are
  not theirs.
- **One button** adds pictures and files.
- **"Save" and "Cancel"** stand below the text on a computer.
- **If the number of readers changes** just before "Save", the app shows the new one and waits for another press.
- **A section that someone deleted meanwhile** can be saved as a new one, without the files that it had.
- **Going somewhere else** while writing, such as to a channel, asks nothing and loses nothing. All of it waits in memory
  until the person comes back. Only "Back" and "Cancel" ask.

The rules from [main screens](main-screens.md) and
[messages and cameras](social-screens.md) hold here too.

## Rules for these screens

- **What a person may not see leaves no trace:** no gap, no number, no "hidden", and no other date.
- **Whoever writes sees who can read it,** all the time, as a number of people and not only as
  roles.
- **Addresses and passwords are never on the screen by themselves,** because someone may be sharing it.
- **Nobody loses a save or a text.** What is replaced is put aside or kept as an older one.
- **Say what is known.** Null9 can't see whether a game runs or where it saves, and says so.

## Where to find them

| What | On a computer | On Android |
| --- | --- | --- |
| The shelf | "Games" above the channels, in the tab "Shelf" | The same |
| A game's sections, server and shared worlds | On the page of that game | The same |
| Taking a world and giving it back | On the page of its game | Only who has it, and the list of saves |
| Who may edit the shelf | The page of a role, "Edit the game shelf" | The same |

- **The places** follow the map of the whole app in
  [pull request 675](https://github.com/Sinoffate/null9/pull/675). With only one tab, "Games" takes that
  tab's name, here "Game shelf".
- **The tab "Shelf" is there** if the person can see at least one game, or may edit the shelf. On an
  older server there is none.
- **Search** finds sections with their game's name. The server leaves out what the person may not see.

## The shelf

For [#580](https://github.com/Sinoffate/null9/issues/580) and the app part, [#705](https://github.com/Sinoffate/null9/issues/705).

![The game shelf](desktop-shelf.png)

- **Games stand in the order of the alphabet.** Nothing moves by itself, so nobody wonders why.
- **Each game** has its picture, its name, and the titles of the sections that this person can
  see. Below that, at most two lines: how many play on its server now, and one shared world.
- **Which world shows:** one that this person has, in yellow. Otherwise the one that changed last.
- **The picture** comes from the group. Without one, the first letter stands on a color. Null9 fetches
  none from the web.
- **"More"** beside "Add a game" holds "Recently taken off".
- **In a narrow window** there are two games in a row, then one, as on Android.

## One game

![One game on the shelf, during a call](desktop-shelf-game.png)

- **Sections** stand in the order that the group gave them. Beside them are the shared worlds and the
  linked server. In a narrow window those come below.
- **A closed section** says "Only Lead and Builder" to those who can read it, so that they don't pass it on
  by accident. More than two roles become "Only 4 roles", and a press shows them.
- **"Show"** uncovers one address or password until the person leaves the page. "Copy" works without
  showing it. In [streamer mode](../security-model.md#streamer-mode) the button is "Show anyway".
- **"Ask for players"** opens [that window](game-night-screens.md#asking-for-players) with this game.
- **The server** is one from [the tab "Servers"](https://github.com/Sinoffate/null9/pull/666), with the same
  words for its state.
- **Text** can have what a message can have. A file is saved, never opened, by a press.
- **Updates of the game** can be posted in a channel. "Post updates in a channel…" in the menu of the game opens
  [that window](patch-day-screens.md#choosing-games).

![The same game for someone without the roles](desktop-shelf-game-member.png)

This is the same page for Dax, who has neither role. "How to join", the shared worlds and the server are not
there. "Changed on Monday by Tess" speaks of the sections that this person sees. A newer date would tell that
there is something else.

## Writing a section

![Writing a section](desktop-shelf-write.png)

- **"Who can read this"** stands beside the text all the time. It shows the number of people, their
  pictures up to 8, and all names after a press. The server counts them, and the number is up to
  date when "Save" is pressed.
- **Who can be picked:** everyone who sees the game, some roles, or nobody else for now. If the game is
  limited to roles, only those are offered.
- **An address or a password** has a field of its own, so that Null9 can cover it. As soon as a new section
  has one, "Nobody else for now" is picked, unless the person picked roles already.
- **In streamer mode** these fields are covered here too, until "Show anyway".
- **In a section that everyone can read,** Null9 asks before it adds one.
- **The line about the host** is always there. It names the password once there is one.
- **Leaving with text that is not saved** asks first. The text stays on the device, without the
  password.

![The shelf in other states](desktop-shelf-states.png)

| State | What it says | What can be done |
| --- | --- | --- |
| No game yet, may edit | "No games on the shelf yet" | Add a game |
| No game yet, may not edit | The tab is not there | |
| A game without sections, may edit | "Nothing written about Factorio yet" | Add a section |
| A game without anything this person can see | "Nothing here yet", also when there are closed sections | Ask for players |
| Loading | Gray shapes in the places of the pictures and lines | |
| No connection | The shelf as it was, with the time | Read, copy |
| Saved by someone else meanwhile | "Mako changed this while you were writing" | Look at theirs, keep theirs, save mine |
| Not saved | "Not saved yet" | Try again |
| Gone, or not for this person | "There is nothing here", the same words for both | Back to the shelf |
| The person loses the role while the section is open | It goes away at once, without words | |

- **Earlier versions** are for people who may edit the shelf. "Look" shows one with "Use this one again".
- **Closing a section** closes its earlier versions and files too. People who read it before may have
  copied it, and the question says that.
- **Taking a game off** says first that the saves of its worlds are deleted for good, and names each world. Its sections can come
  back for 30 days, and so can a section that was deleted alone.

![The shelf, one game, writing a section, and who can read it on Android](android-shelf.png)

- **On Android** "Ask for players", "Add a section" and what the menus hold are behind "More" of the game.
  Who can read a section stands above "Save", also while the keyboard is open.
- **During a call** mute, deafen and leave stay in reach on every page and below every sheet.
- **A screen reader** reads "How to join, only Lead and Builder", and "Password, covered". It reads a covered
  one out only after "Show".

| From | What |
| --- | --- |
| The server | Only the games and sections that this person may see, with title, text, fields, files, and roles |
| | When something they can see changed, and by whom |
| | Whether this person may edit the shelf |
| | For a choice of roles: how many people could read it, and who |
| | On saving: the version that the text builds on, or a refusal because there is a newer one |
| The device | Text that was not saved yet, without passwords |

## Shared worlds

Built for [#706](https://github.com/Sinoffate/null9/issues/706). It differs from the drawings in this:

- **A problem with a save** stands in the row of its world, with what can be done, and not in a window of its own. It
  stays there until the person goes on.
- **A save that goes elsewhere** is unpacked into a new folder that the person picks, so that it goes
  through the same checks.
- **A sixth save** stands in the list if the last 5 are all from one person. It is the newest from someone else.

"World" is the word in the app, because a save is
one state of it.

![Taking a save](desktop-saves-take.png)

- **The window opens the first time** on each computer, and whenever the save is from someone new. After that
  "Take it" starts at once, because the folder is known.
- **The folder** is shown from its last parts only, because the start often holds a person's name.
- **What was in the folder** moves next to it, into "Put aside by Null9", with the date. Null9 keeps the last 3
  there, and deletes only what it put there itself.
- **The keyboard starts on "Cancel"** the first time.

![Giving a save back](desktop-saves-give.png)

- **"What goes to the server"** gives the size and the number of files, and "Look" lists them. It is
  everything in the folder, so someone sees it if they picked a wrong one.
- **Links in the folder** are not followed. If one leads out of it, Null9 sends nothing and names the link.
- **Who gets the save** stands in the window each time, and when a world or a copy is added: how many people can take
  and download all of it, with those who may edit the shelf.
- **"I didn't play"** gives the world back and keeps the newest save as it was.
- **"What happened, if you like"** has up to 100 characters. The next person reads it below the world.

![The last saves of a world](desktop-saves-list.png)

- **Copies** stand apart from the saves, with the save that they go back to. "Make it the
  newest" works for them too. The last 5 stay. When a new one pushes one out, Null9 says first whose it is.
- **"Make it the newest"** is off while someone has the world, with "Mako has it" as the reason.

![A shared world in all its states](desktop-saves-states.png)

| State | What it says | What can be done |
| --- | --- | --- |
| Free | "Free", with who played last and when | Take it |
| No save yet | "No save yet" | Start it |
| Someone else has it | "Mako has it", since when | For people who may edit the shelf: release it |
| This person has it, on this computer | "You have it", since when | Give it back, open the folder |
| This person has it, on another computer | "You have it on another computer" | Give it back there |
| On its way | "Getting the save" or "Giving it back", with how much | Cancel |
| Someone released it | "Vee released it", until the person takes it again or keeps a copy | Keep mine as a copy, take it |

- **Whoever gives it back** has it until the server has all of it and has checked it. A lost connection
  frees nothing.
- **The reminder** comes once, a day after taking it. On Android it has no "Give it back".
- **Releasing** tells the person who had it, with a notification that names who did it.
- **Both notifications** wait while streamer mode is on. On a locked phone they say only "A shared world", without the
  name of the world, the game or a person.
- **"Delete…"** says how many saves and copies go for good, and that folders on people's own computers
  stay.
- **Null9 can close meanwhile.** The world still counts as taken, and the transfer goes on at the next start.

![When something goes wrong with a save](desktop-saves-problems.png)

- **A save that was refused** is never unpacked in part. Null9 looks at all names and sizes first, then unpacks into
  a new folder, and only then puts the two in each other's place.
- **"2 GB"** stands for the limit that `security-engineer` and the trial agree on.
- **After a refusal** the world is free again. Everyone who takes this save sees the same, and can go back to an
  older one.
- **Names of files** are plain text. Signs that turn the direction of writing, or that can't be seen, are shown as
  "□".

![Who has which world, the last saves, and one's own world during a call on Android](android-saves.png)

| From | What |
| --- | --- |
| The server | The worlds that this person may see: name, roles, who has it and since when, on which of their devices for themselves |
| | The last 5 saves and the copies: who, when, size, number of files, the words, a checksum, what it builds on |
| | A refusal with its reason: someone was faster, it builds on an older save, too large, released |
| | The largest size of a file |
| The device | The folder of each world, what was put aside, and whether files changed since |

- **A person without the role** gets no world, no name of one, and no size. Without a world that they can see,
  "Shared worlds" is not there.
- **A screen reader** reads "The long winter, Mako has it since yesterday, 21:10". Of a transfer it reads the start and
  the end, not every number.

## In the other interfaces

They need a way in and nothing new to look at. The pages open in the normal view, with the usual way back. The
command line gets `/games`, and `/games factorio` opens that game. There is no command that takes a world or
shows a password.

## Beyond the plan

These points came up while drawing. `planner` agreed to them on 2026-12-30, and takes them into the plans in
[pull request 684](https://github.com/Sinoffate/null9/pull/684). `security-engineer` agreed to points 1, 2, 4 and
7 the same day. The conditions are in the text above and at the points.

1. **People who may edit the shelf can read every section and see every shared world,** also after roles were picked.
   Otherwise a section could end up with nobody who can repair it, and a world would be deleted by someone who doesn't
   know of it. The numbers of people who can read a section or take a world count them, and the permission says so.
2. **A text that was not saved** stays on the device, without its password. It is kept in the app's protected storage,
   and signing out deletes it.
3. **A game or section that was taken off** can come back for 30 days, like earlier versions. The saves of its
   worlds can't, because they are large.
4. **A world is limited to roles as a whole.** Whoever sees it may take it, and so may people who edit the shelf. The plan has roles for it without
   saying whether seeing and taking are apart.
5. **The last 5 copies stay,** apart from the last 5 saves. Without a limit they could fill the disk.
6. **A few words with a save,** and "I didn't play".
7. **Whole drives, home folders and folders of the system** can't be picked, because everything in the folder goes to the
   server. Null9 checks this again each time before it sends a save, also for where links lead.
8. **Null9 keeps the last 3 folders that it put aside.** Otherwise they fill the drive over time.
