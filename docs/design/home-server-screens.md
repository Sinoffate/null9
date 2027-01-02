# Screens for the home server

**Status:** Proposals for release 0.5.2
([#599](https://github.com/Sinoffate/null9/issues/599)). The project owner has not seen them
yet. What each part does comes from the plan in
[pull request 549](https://github.com/Sinoffate/null9/pull/549), and how a restart works from the
record in [pull request 636](https://github.com/Sinoffate/null9/pull/636). Both are still in
review. What the screens added is listed under [beyond the plan](#beyond-the-plan).

The rules from [main screens](main-screens.md) and
[messages and cameras](social-screens.md) hold here too.

## Rules for these screens

- **Say only what is known.** "Stopped", "does not answer" and "not known" are three different
  things, and a number that may be old is not shown.
- **State is always in words** beside its sign, never only a color.
- **An address is never on the screen by itself,** because someone may be sharing it.
- **What a person may not see leaves no trace:** no gap, no number and no "hidden".
- **On an older server,** or where the host set up neither part, none of this is there.

## Where to find them

| What | On a computer | On Android |
| --- | --- | --- |
| Game servers | "Games" above the channels, below "Events", under the tab "Servers". "Game servers" where the page has no other tab | The same |
| New on Plex | "Plex", below that, in the tab "New" | The same |
| Which game servers a server shows | The server's settings, "Game servers" under "Connections" | The same |

The places follow the map of the whole app in
[pull request 675](https://github.com/Sinoffate/null9/pull/675), which puts pages that belong together
behind one line.

- **The line** is there if the person can see at least one. The number beside it counts
  who plays on those, and is left out at zero or if none of them says so. Once a server has a
  [game shelf](https://github.com/Sinoffate/null9/issues/580) too, the line becomes "Games", and this page is its
  tab "Servers".
- **"Plex"** has the tabs "New" and "Requests", where people [ask for films](../media-requests.md).
  "New" is there if the host
  [named the group's Plex server](https://github.com/Sinoffate/null9/pull/530). With only one of the
  two there are no tabs, and the line says "New on Plex" or "Requests on Plex". The number beside it is what was added since the
  person last opened the page. It is quiet, not yellow, because it is not a message to them.

## Game servers

For [#602](https://github.com/Sinoffate/null9/issues/602).

![The game servers](desktop-game-servers.png)

- **The order** is that of the host's list. It never changes by itself, so nothing moves
  away under the pointer.
- **Each one** has its name, the game, its state, and the map if the game tells it.
- **What a game can't tell** is said once: "Null9 can't see how many are playing", because the host can hide the numbers too. It never
  shows as 0.
- **"Join"** opens Steam at that game server, for games where that works. For the others, the
  button is "Copy address". If the host gave no address, there is neither.
- **On Android** it is always "Copy address", because the games are on another device.
- **"Asked 12 seconds ago"** counts up, and starts again with each answer. There is no button to ask
  sooner, because the game servers are asked every 30 seconds.

![A game server in all its states](desktop-game-servers-states.png)

| What is known | What it says | What can be done |
| --- | --- | --- |
| It answers, with a number | "3 of 20 are playing", or "Nobody is playing" | Join, Restart |
| It runs, and the game tells no number | "It runs" | Join, Restart |
| Its container runs, but it does not answer | "It runs, but does not answer" | Restart |
| Its container is stopped | "Stopped" | None |
| Its container is not there | "Not found" | None |
| It does not answer, and is not in Docker | "No answer since 13:47" | None |
| It is restarting | "Restarting", with who and when | None |
| It is still stopped 5 minutes after a restart | "It did not start again" | None |
| No new answers for 2 minutes | "Not known", and one line above all of them | None |

- **"Join" or "Copy address"** stands on each game server. Everything else is in its menu.
- **"Restart…"** is only in the menu, so that nobody presses it instead of "Join". It needs the permission and
  a container in the host's list. If either is missing, it is not there.
- **"Show address"** in the menu opens a small window. In
  [streamer mode](../security-model.md#streamer-mode) it stays covered until "Show anyway", and
  copying still works.
- **"Who is playing"** is there only if the host shows names. They are names in the game, so they
  link to nobody's profile. Streamer mode covers them too, here and in the question before a restart.
- **Text from a game server** is plain text on one line, cut with "…" when it is too long. The name and the
  game come from the host's list, never from the game server. If the host wrote no game, only the name shows.

### Restarting

For the app part of [#601](https://github.com/Sinoffate/null9/issues/601).

![The question before a restart](desktop-game-server-restart.png)

- **The question starts with who is playing,** and keeps that up to date while it is open. The names are there
  only if the host shows them.
- **If nobody plays,** it says "Nobody is playing now", without the warning sign. If the game does not
  tell, it says that Null9 can't see it.
- **The keyboard starts on "Cancel".** Escape cancels too.
- **After the press** the window closes, and the state is "Restarting". The person can go elsewhere.
- **10 minutes** have to pass before the next restart, whoever did the last one. Until then "Restart…" is off
  in the menu, with the time below it.
- **If the restart does not begin** within a minute, the line says so and "Restart…" works again.
- **During a call** mute, deafen and leave stay in reach. On a computer the question leaves the call panel
  free, and on Android it ends above it. The same goes for the menu and every other page here.
- A screen reader reads "Friends' world, Minecraft, 3 of 20 are playing". A new number is
  not read out. "Restarting" and how it ended are, for the person who asked.

![The list, the menu of one, the question during a call, and a restart on Android](android-game-servers.png)

### What a server shows

![The host picks which game servers a server shows](desktop-game-servers-settings.png)

- **Every switch starts off.** A press on it counts at once.
- **It needs two things:** an account that runs the installation, and the permission to manage this
  server.
- **The note says who sees them.** For a game server that is linked to a closed section of the
  [game shelf](https://github.com/Sinoffate/null9/issues/580), its line says "Only people who can open its
  section see it".
- **The permission "Restart game servers"** is on the page of a role, with the words "They can end a
  running game for everyone in it".

![Nothing set up, without the right to choose, and one that is gone from the list](desktop-game-servers-settings-states.png)

- **One that is gone from the host's list** is not on the page in the app, unlike in the drawing. Nobody sees it, and the next choice drops it.

- **For someone who can't choose,** the page gives no names and no number. Otherwise it would tell them of
  game servers that are hidden from them.

| From | What |
| --- | --- |
| The server | For each game server that this person may see: id, name, game, state, players, places, map, address, and names if shown |
| | When the last answer came, as a time by the server's clock |
| | Whether it can be restarted, whether this person may, and from when |
| | Who restarted it last, when, and whether it began and ended well |
| | For the host: the whole list, with what each entry can do |
| The device | Whether Steam can open an address |

## New on Plex

It gets its issue once the Plex sign-in is built. The button "Watch together…" waits for
[#529](https://github.com/Sinoffate/null9/issues/529) too, and is left out until then.

![What is new on Plex](desktop-plex-new.png)

- **It shows the last 30 days,** the newest first, from the group's Plex server only. Other Plex servers of the person
  never show here, so nobody shares a private library by accident.
- **New episodes** of a series are one entry, with their number.
- **"New"** marks what was added since the last visit. It goes away at the next one.
- **While it loads,** gray shapes stand in the places of the pictures. A picture that does not load is
  a plain box with the title.
- **All titles and pictures in these drawings** are made up.

![One title](desktop-plex-title.png)

- **"Watch together…"** opens the window for watching a video, with this one picked. Nothing starts before the
  person chose a voice channel there.
- **For a series,** the window lists the new episodes, and each has its own "Watch together…".

![Telling a channel about a title](desktop-plex-tell.png)

- **Nothing is posted by itself.** Only channels in which the person may write are offered.
- **The window says who reads the title,** because that includes people who can't open the Plex server.
- **The message holds words only:** title, year, length, and the ids at Plex. Each app gets the picture from
  Plex by itself, so no picture goes to the Null9 server.

![Signing in, no access, no answer, nothing new, in a channel, and the notification](desktop-plex-states.png)

- **"Tell me about new ones"** starts turned off, and is a choice for each device. The device can only
  look while Null9 runs on it. On Android that includes the background, as far as the phone allows it.
- **One notification an hour at most,** for everything since the last. None comes in "Do not
  disturb" or in streamer mode. On a locked phone it says only "New on Plex".
- **If the Plex server stops answering** while titles are on the page, they stay, with the line "The Plex server does not
  answer" above them.
- A screen reader reads a title as "Last Light Harbor, film, 2025, 1 hour 52 minutes, new".

![The shelf, one title, telling a channel, and the message on Android](android-plex.png)

![Choosing game servers, nothing set up, no news, and not signed in to Plex on Android](android-home-server.png)

| From | What |
| --- | --- |
| Plex, to the person's device | What was added, with pictures, only from libraries that they can open |
| The server | The id of the group's Plex server |
| | A message with a title and its ids, and a text for older apps |
| The device | The last visit, and whether to tell the person |

## In the other interfaces

They need a way in and nothing new to look at. Both pages open in the normal view, with the usual
way back. The command line gets `/servers` and `/plex`. There is no command that restarts, because it
would go around the question.

## Beyond the plan

These points came up while drawing. `planner` agreed to them on 2026-12-30, and the plan says the same.
`security-engineer` [agreed too](https://github.com/Sinoffate/null9/pull/666), with the conditions
below, and looks at both parts again once they are built.

1. **Every member who sees a game server sees who restarted it last.** The plan had the name only in the
   log. People who were thrown out of a game would otherwise ask around.
   - Only the last restart shows. Earlier ones are in the log, for those who may read it.
   - The name is looked up each time, so a deleted account shows as "Deleted account".
2. **The host can say that a game's number is wrong.** Valheim with crossplay always
   reports 0, and "Nobody is playing" would lead someone to end a running game.
3. **"Join" needs a numeric address,** but the host may write a name. The app looks the name up on the
   person's own device, only once they press "Join" and never when the page opens.
   - The link for Steam is built only from a checked numeric address and a port from 1 to 65535. Nothing else
     that the host wrote goes into it.
   - Addresses in a home network are fine. The device's own (`127.0.0.0/8` and `::1`) are refused, and so is
     anything that is not a host and a port.
   - "Copy address" copies only a host and port that passed the same check.
   - If the check or the lookup fails, the line says "This address does not work. Whoever runs this server can
     correct it".
4. **Someone who manages the server but can't choose** learns nothing about hidden game servers from
   the settings: no number, no gap and no word that there are any.
5. **A title posted to a channel** is readable for people who can't open that Plex server. On the shelf
   nobody sees such titles. Here a person decides it, and is told in plain words first.
   - The message has only the title and its details, and nothing that gives access to the film.
   - The shelf asks only the group's Plex server, and only for what this person may open there. It never looks at
     their whole account.
