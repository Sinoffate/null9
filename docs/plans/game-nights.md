# Game nights and hanging out

Nineteen features that the project owner picked on 30 December 2026, in five small releases
after 0.5.0. The owner chose the same day that they come before the developer tools of 0.6.0.
**Nothing of it is built.** The owner also asked for as much as possible to be built at the same
time. So work on all five starts now where it can, and the order says what is reviewed and
released first. The owner can change the order.

## The five releases

| Release | Features | Why together |
| --- | --- | --- |
| **0.5.1 Game night** | [Ask for players](#ask-for-players), [game night vote](#game-night-vote), [team splitter](#team-splitter), [session timer](#session-timer) | They need only the Null9 server and parts that exist: messages, notifications, temporary channels and moving people |
| **0.5.2 Home server** | [Game server status](#game-server-status), [server room](#server-room), [Now on Plex](#now-on-plex) | They reach other servers of the group, so `security-engineer` checks them as one |
| **0.5.3 Memories** | [Photo wall](#photo-wall), [quote book](#quote-book), [achievements](#achievements), [celebrations](#celebrations), [group stats](#group-stats) | Pages that the server keeps for a group, with the same rules for taking things out |
| **0.5.4 The table** | [Whiteboard](#whiteboard), [dice and tabletop](#dice-and-tabletop), [tournament brackets](#tournament-brackets) | The tabletop map is a whiteboard with tokens |
| **0.5.5 Sound** | [Voice effects](#voice-effects), [positional voice](#positional-voice), [sound rooms](#sound-rooms), [shared music](#shared-music) | They change what people hear in a call, and need trials on real computers |

- **Fixes in between** take the next free number, so these numbers can move up.
- **"Ask for players" can start before 0.5.0 is out,** once
  [polls](https://github.com/Sinoffate/null9/issues/477) are merged. It builds on their card and
  changes the same chat code. 0.5.0 does not wait for it.
- **Work that starts before 0.5.0 is out** stays behind one switch, shared by
  everything that comes after 0.5.0, or waits. The
  [switch for 0.5.0](step-5-social.md#keeping-it-out-of-040) goes away once 0.4.0 is tagged.
- **Events with reminders** move here from step 7 of the [roadmap](../roadmap.md), because the
  game night vote ends in one.
- **Trials for 0.5.5 can run early,** next to other work, because they decide what is possible.

## Rules for all of them

- Everything stays on the group's own server. No new company is contacted, except where a feature
  below says so.
- An older app shows a new kind of card as a plain message, in the same way as a poll.
  An [event in a text channel](../server-api.md#posting-an-event-in-a-text-channel) is the
  exception: it is no message, so that nobody without access can come across it, and an older app
  doesn't show it.
- What the server newly keeps about a person is deleted with their account, and goes into the
  table in [children's privacy](../childrens-privacy.md).
- What others say about a person or give to them shows only after that person agreed. Anyone can
  take out what is about them.
- [Streamer mode](../security-model.md#streamer-mode) hides the addresses of game servers.
- `ux-engineer` draws the screens of a release before its app part is built, for desktop and
  Android.

## 0.5.1 Game night

| Task | Owner | Needs |
| --- | --- | --- |
| [#550](https://github.com/Sinoffate/null9/issues/550) Design the screens | `ux-engineer` | |
| [#551](https://github.com/Sinoffate/null9/issues/551) Ask for players | `software-engineer` | [#550](https://github.com/Sinoffate/null9/issues/550), [#477](https://github.com/Sinoffate/null9/issues/477) |
| [#552](https://github.com/Sinoffate/null9/issues/552) Events with reminders | `software-engineer` | [#550](https://github.com/Sinoffate/null9/issues/550) |
| [#553](https://github.com/Sinoffate/null9/issues/553) Game night vote | `software-engineer` | [#552](https://github.com/Sinoffate/null9/issues/552), [#477](https://github.com/Sinoffate/null9/issues/477) |
| [#554](https://github.com/Sinoffate/null9/issues/554) Team splitter | `software-engineer` | [#550](https://github.com/Sinoffate/null9/issues/550) |
| [#555](https://github.com/Sinoffate/null9/issues/555) Session timer | `software-engineer` | [#550](https://github.com/Sinoffate/null9/issues/550) |

**Done when:** the group plans a game night, plays it in teams and comes back together, all from
Null9.

### Ask for players

"Who's up for a game?" as a card in a text channel.

- **What it does:** someone names a game, how many people they need, and "now" or a time. Others
  press "I'm in", and can take it back. It starts when it is full and its time has come, or when the
  person who asked presses "Start". Then the card gets a voice channel, and everyone who is in gets
  a notification with a button to join it.
- **The channel** is a temporary one if the person who asked may make those. If not, they pick one
  that exists.
- **Nobody is put into a call,** and no microphone opens, until they press the button.
- **With the [shared game list](https://github.com/Sinoffate/null9/pull/541),** the app offers games
  that people here have in common. It works without the list: any name can be typed.
- **It ends** when it starts, when the person takes it back, or 2 hours after its time.
- **Left out:** finding strangers, ranks, and requests that repeat.

### Game night vote

- **What it does:** someone picks up to 10 games and up to 10 times. People choose every one that
  suits them. When the vote ends, the game and the time with the most votes become an event. The
  person who made the vote decides a tie.
- **An event** has a title, a time, a voice channel, and a list of who comes. Everyone sees the time
  in their own time zone. Those who come get a reminder 15 minutes before, and can turn that off.
- **Events also work without a vote.**
- **Needs:** [polls](https://github.com/Sinoffate/null9/issues/477), and a new permission to make
  events.
- **Left out:** events that repeat, and links to other calendars. Both can follow.

### Team splitter

- **What it does:** someone in a voice channel picks the number of teams and presses "Shuffle".
  They can drag people between teams before anything happens. "Split up" moves each team to a
  temporary channel of its own. "Bring everyone back" returns them.
- **An empty team channel stays** while the call is split, so that people can come back to it. All of
  them go once everyone is brought back, or 5 minutes after the last one got empty.
- **Needs:** `move_members`, which exists. Someone without it can still shuffle and show the teams.
- **Someone who shares their screen or streams** is asked first, because moving would end it.
- **Bringing back** only moves people who are still in a team's channel. It works after a restart
  of the server too.
- **Left out:** teams by skill. Null9 does not rate people.

### Session timer

- **What it does:** a countdown in a voice channel that everyone there sees, with a sound at the
  end. It can repeat, for rounds and breaks.
- **The server keeps only when it ends.** Each app counts down by the server's clock, in the way
  that [watching together](https://github.com/Sinoffate/null9/pull/530) measures it.
- **When a call is split into teams,** its timer runs on in every team's channel. It ends when nobody
  is left in the channel or its teams.
- **Everyone in the channel can start one.** The person who started it, or someone with
  `move_members`, can stop it. Each person can turn the sound off.
- **Left out:** talking time for each person.

## 0.5.2 Home server

| Task | Owner | Needs |
| --- | --- | --- |
| [#599](https://github.com/Sinoffate/null9/issues/599) Design the screens | `ux-engineer` | |
| [#600](https://github.com/Sinoffate/null9/issues/600) Game server status, on the server | `infrastructure-engineer` | A trial |
| [#601](https://github.com/Sinoffate/null9/issues/601) Server room, on the server | `infrastructure-engineer` | [#600](https://github.com/Sinoffate/null9/issues/600), a decision record |
| [#602](https://github.com/Sinoffate/null9/issues/602) Both in the app | `software-engineer` | [#599](https://github.com/Sinoffate/null9/issues/599), [#600](https://github.com/Sinoffate/null9/issues/600), [#601](https://github.com/Sinoffate/null9/issues/601) |

Now on Plex gets its issue once the Plex sign-in of [#529](https://github.com/Sinoffate/null9/issues/529) is built.

### Game server status

- **What it does:** a panel with the group's own game servers: up or down, how many people play,
  the map if the game says it, and "Join".
- **Which games:** the owner named six to start with. What each can tell comes from the protocols'
  own pages and from [GameDig](https://github.com/gamedig/node-gamedig/blob/master/GAMES_LIST.md), an
  open source library for this. A trial has to confirm it.

  | Game | How many play | Through |
  | --- | --- | --- |
  | Minecraft Java | Yes | [Its status request](https://minecraft.wiki/w/Java_Edition_protocol/Server_List_Ping) |
  | Rust, Killing Floor 2 | Yes | [Valve's server queries](https://developer.valvesoftware.com/wiki/Server_queries) |
  | Valheim | Only if the server runs with `-public 1`, which also lists it publicly. With crossplay it always reports 0 | The same |
  | Factorio | Only for servers in its public list | [Factorio's own website](https://wiki.factorio.com/Matchmaking_API), so it is left out at first |
  | Terraria | Only with the server add-on TShock | An interface of TShock that needs a token, so it is left out at first |

- **Other games** often use Valve's queries too. For the rest, and for Factorio and Terraria, the panel says
  "running" or "stopped" if the [server room](#server-room) is on, because Docker knows that.
- **"Join"** opens Steam at that server, for games that support
  [Steam's link](https://developer.valvesoftware.com/wiki/Steam_browser_protocol). The link needs a
  numeric address, not a name. If the host wrote a name, the app looks it up on the person's own
  device and checks the result. We found no documented link for Minecraft Java, so there the button
  copies the address.
- **The Null9 server asks no game server itself.** If people could enter addresses in the app, a
  stolen admin account could use the Null9 server to search the host's home network. So the host
  lists the game servers in a file on the machine. A small separate program asks only those, and
  writes the answers to a folder that the Null9 server reads. It holds no secret and no control over
  Docker.
- **The host can mark a player count as wrong,** such as the 0 that Valheim reports with crossplay.
  Otherwise people would think that nobody is playing, and restart it.
- **Names of players stay hidden** unless the host turns them on, because some of them may not use
  Null9. Nothing is stored.
- **Left out:** public server lists, and history.

### Server room

- **What it does:** "Restart" next to a game server in that panel. The app first says who is
  playing, and asks.
- **Who may:** a new permission that only the owner of the server has at first. Every restart is in
  the server's log, with the name of who did it. Every member who sees the game server also sees who
  restarted it last, and when, but no earlier restarts.
- **Needs a decision record and a close look from `security-engineer`,** because whoever controls
  Docker controls the machine. The proposal follows
  [decision 0012](../decisions/0012-server-updates-from-the-app.md):
  - A second program, off by default, holds that control. It has no network and is separate from
    the one that asks for the status.
  - The host lists on the machine which containers it may restart. The app can't add one.
  - The Null9 server can only leave an empty file with the number of a listed server. The second program
    looks that number up in the host's list, and acts on nothing else from the request. So someone who
    took over the Null9 server could restart those game servers, and nothing else.
  - It tells the Null9 server only whether each listed container runs.
  - It only restarts, and each server at most once in 10 minutes.
- **We looked at a ready-made [filter for Docker](https://github.com/Tecnativa/docker-socket-proxy).**
  Its switch for restarts also allows stopping and killing, and we found no way to limit it to
  some containers.
- **No password again** for a restart. It only ends a game, and the limits above keep the harm small.
  That changes if this part ever touches files or settings.
- **Left out:** starting and stopping, consoles, settings, backups, and game servers that don't run in
  Docker.

### Now on Plex

- **What it does:** a "New on Plex" shelf with what was added lately, a notification for people who
  want one, and "Watch together".
- **Each person's own app asks Plex,** with the sign-in from
  [watching together](https://github.com/Sinoffate/null9/pull/530). So the Null9 server never
  contacts Plex or holds a sign-in, and the shelf shows nobody titles from a library they can't open.
- **The app uses the token that Plex gives for that one server,** never the one for the whole account. It
  talks only over HTTPS with a checked certificate, and follows no redirects.
- **It posts nothing by itself.** Anyone can press "Tell the channel" to post a title. The app says first
  that everyone in the channel can read it, also people who can't open that library.
- **Why not a post from the server:** Plex can report new titles to an address by
  [webhooks](https://support.plex.tv/articles/115002267687-webhooks/). They belong to a whole
  account and also report what people play. The page describes no signature to check. The other way
  is the owner's Plex sign-in on the Null9 server, which #530 rules out.
- **Needs:** the Plex part of [#529](https://github.com/Sinoffate/null9/issues/529), and a trial.

## 0.5.3 Memories

| Task | Owner | Needs |
| --- | --- | --- |
| [#571](https://github.com/Sinoffate/null9/issues/571) Design the screens | `ux-engineer` | |
| [#577](https://github.com/Sinoffate/null9/issues/577) Photo wall | `software-engineer` | [#571](https://github.com/Sinoffate/null9/issues/571) for the app part |
| [#579](https://github.com/Sinoffate/null9/issues/579) Quote book | `software-engineer` | [#571](https://github.com/Sinoffate/null9/issues/571) for the app part |
| [#581](https://github.com/Sinoffate/null9/issues/581) Achievements | `software-engineer` | [#571](https://github.com/Sinoffate/null9/issues/571) for the app part |
| [#583](https://github.com/Sinoffate/null9/issues/583) Celebrations | `software-engineer` | [#571](https://github.com/Sinoffate/null9/issues/571) for the app part |
| [#715](https://github.com/Sinoffate/null9/issues/715) Group stats | `software-engineer` | [#571](https://github.com/Sinoffate/null9/issues/571) for the app part |

### Photo wall

- **What it does:** "Put on the wall" on a picture in a channel. The wall shows them by month, and
  one from this day a year ago.
- **Who sees a picture:** only people who can see the channel it comes from.
- **The person who posted it** is told, and can take it off. Then only they can put it back.
  Deleting the message takes it off too.
- **"It shows me. Take it off"** is there for everyone who can see a picture, because the app can't know
  who is in it. After that nobody can put the picture back. Each person can do this 20 times a day, so
  that nobody empties the wall.
- **Video clips** show as a file to download at first, because the app does not play video files.
- **Left out:** albums, editing, and finding faces.

### Quote book

- **What it does:** "Save as a quote" on a message, or typing what someone said, with who and when.
  There is a page of quotes of up to 300
  characters, and a button for a random one.
- **From a message,** the quote shows at once. The person is told, and can take it out for good. A
  switch, "Others may quote me", stops all of them.
- **Typed by someone else,** it waits until the person quoted says yes, because it can be false or
  mean. It goes away when they leave the server.
  The question ends after 30 days, and nobody can ask the same person more than three times a day.
  Whoever typed it is not told about a no.
- A quote from a message follows who can see its channel. A typed one is for all members.
- **Never from the sound of a call.** People type it.

### Achievements

- **What it does:** badges that the group makes up, with a name, an emoji and a reason. They show on
  a person's profile in that server.
- **Who may** make and give them: a new permission. A badge shows only after
  the person said yes, and they can hide it later.
- **Left out:** badges that Null9 gives by watching what people do.

### Celebrations

- **What it does:** a person can add a day of the year with a few words of their own. On that day,
  the server's channel for it shows a small celebration. A year as a member can count too, if
  that person turns it on.
- **The app never asks for a birthday or a year.** [Our rules](../childrens-privacy.md#rules-for-every-feature)
  forbid asking for a birth date. A person picks any day they like, and what to call it.
  The app itself never calls it a birthday, and the server refuses a year.
- **Only people who can see that channel** see it, and the person can remove their day at any time.
- **Off until someone adds a day.** Nobody can add one for another person.

### Group stats

- **What it does:** hours together in calls, most-played games and the longest calls.
- **Off for everyone until they join in.** The app shows first what is counted. Only time with at
  least two people who joined in counts, and only from then on.
- **What the server keeps:** a total for each game and month, with how many people played it. A total for
  each person and month. The ten longest calls of each voice channel with the names of those who joined in. With
  one list for the server, a missing call would tell people about a channel that is closed to them. No
  times of day.
- **To count the players of a game,** the server has to remember who played it, without their hours.
  It deletes that at the end of the month, or as soon as the person leaves the stats, and keeps only the
  number. Nobody in the app sees it.
- **Games** count only if the person also [shows which game they play](../security-model.md#which-game-someone-plays).
- **How long:** the totals of a month, and a call in the list, are deleted after a year. A person's own go at once when they
  leave the stats, and so does their name on the calls. The totals of games stay until then, because
  they hold no names. The app says so before someone joins in.
- **Who sees what:** only members who joined in see the page, and each sees their own hours. A call in the
  list shows only to those who can see its channel.
- **Hours of others show only from three people on,** because with two each could work out the other's. For the
  group, at least three people were counted in that month. For a game, at least three of them played it.
- **These hours are rounded** to tens, or say "under 10", so that nobody can work out one person's.
- **When an account is deleted,** the same goes as for leaving.
- **This changes a promise.** Today the server never stores which game someone plays. The pull request that
  builds this also changes the security model.

## 0.5.4 The table

| Task | Owner | Needs |
| --- | --- | --- |
| [#573](https://github.com/Sinoffate/null9/issues/573) Design the screens | `ux-engineer` | |
| [#585](https://github.com/Sinoffate/null9/issues/585) Whiteboard | `software-engineer` | [#573](https://github.com/Sinoffate/null9/issues/573) for the app part |
| [#587](https://github.com/Sinoffate/null9/issues/587) Dice and the list of turns | `software-engineer` | [#573](https://github.com/Sinoffate/null9/issues/573) for the app part |
| [#589](https://github.com/Sinoffate/null9/issues/589) Tournament brackets | `software-engineer` | [#573](https://github.com/Sinoffate/null9/issues/573) for the app part |

Tokens on a map get their issue once the whiteboard is built.

### Whiteboard

- **What it does:** a board in a voice channel, next to shares and cameras. Pen, lines, shapes, text,
  an eraser, a pointer that fades, and a picture as background, such as a map. People see each
  other draw. A board can be kept, and saved as a picture.
- **Who may draw:** those who may write in that channel. Each person can undo and erase
  their own strokes. Who made the board, or someone with `manage_messages`, can erase the others too, and
  clear it.
- **A board that nobody keeps** is deleted 10 minutes after the call is empty.
- **The server keeps the board and can read it,** like messages in a channel. Otherwise nobody who
  comes later could see it. The app says so the whole time a board is
  open, and does not show "Encrypted" on it. The security model says it too.
- **Only people who can see the channel** get the board, and the server checks it. A kept board is deleted
  with its channel, like the messages there.
- **Limits** on strokes, size and speed keep one person from slowing down everyone. The server
  accepts only the shapes it knows.
- **Later:** drawing on a shared screen, in step 6, can use the same tools. It needs its own look at
  encryption, because a share is hidden from the server.
- **Left out:** endless boards, sticky notes, and several pages.

### Dice and tabletop

- **What it does:** dice such as `2d6+3` that everyone sees fall, a list of whose turn it is, and
  tokens on a whiteboard with a grid.
- **The game master:** one person at a time can take this part, if they may write in the channel. It
  needs no new permission, and everyone sees who it is. Only they see their hidden rolls. Others
  don't learn that there was one.
- **Rolls and the list of turns** are deleted 10 minutes after the call is empty.
- **The server rolls,** so nobody can change their app to roll better. The host could.
- **Left out:** character sheets, the rules of particular games, and hiding parts of the map.

### Tournament brackets

- **What it does:** a bracket for up to 32 people or teams, where the loser is out, or a table where
  everyone plays everyone. It says who plays next, and tells them.
- **Who may start one:** anyone who may write in the channel.
- **Results:** the person who runs it enters them, or lets players do that. A wrong one can be
  corrected until the next match has a result.
- **Teams** can come from the [team splitter](#team-splitter).
- **Left out:** a second chance for losers, prizes, and reading scores from games.

## 0.5.5 Sound

| Task | Owner | Needs |
| --- | --- | --- |
| [#575](https://github.com/Sinoffate/null9/issues/575) Design the screens | `ux-engineer` | |
| [#592](https://github.com/Sinoffate/null9/issues/592) Voice effects | `network-engineer` | A trial, [#575](https://github.com/Sinoffate/null9/issues/575) |
| [#594](https://github.com/Sinoffate/null9/issues/594) Positional voice | `network-engineer` | A trial, [#575](https://github.com/Sinoffate/null9/issues/575) |
| [#596](https://github.com/Sinoffate/null9/issues/596) Sound rooms | `software-engineer` | [#575](https://github.com/Sinoffate/null9/issues/575) for the look |

Shared music gets its issue once the server's record and the Plex part of [#529](https://github.com/Sinoffate/null9/issues/529) are built.

### Voice effects

- **What it does:** a higher or lower voice, a radio and two robots, with a test that plays it back
  before anyone hears it. A key can turn it on and off.
- **The test mutes the person,** and they stay muted until they unmute.
- **It ends with the call,** so that nobody starts the next one with it by surprise.
- **If it fails, the person is muted.** Their normal voice never gets through by accident.
- **The two robots:** one follows the melody of the voice, and one stays at one tone.
- **It runs on the speaker's own device,** after the noise removal and before the encryption.
- **Others see a small sign** while someone uses one. While two people
  [compare codes](../call-keys.md) by voice, the app turns it off. If the other person shows
  the sign, a warning stands above the code, but "Codes match" always works. Otherwise a server that lies
  about the sign could hold up the comparison.
- **Changing the pitch takes time.** The [target](step-2-voice-proof.md) of 120 ms from mouth to ear still holds. A trial measures the delay
  first. The radio and the robot with the melody need almost
  none, and the robot at one tone adds [about 10 ms](https://github.com/Sinoffate/null9/pull/701).
- **Left out:** sounding like a certain person.

### Positional voice

- **What it does:** a person places the others around themselves on a small picture, and hears each
  from that side. It is for headphones.
- **Only on the listener's device.** Nobody else sees where they put people.
- **Needs a trial:** the media library has to play each voice at its own place without more delay.
- **Left out:** positions from inside a game.

### Sound rooms

- **What it does:** a voice channel can have a mood: rain, a tavern or the hum of a spaceship.
- **Each app plays it by itself,** so it uses no upload and is not part of the call. Each person sets
  how loud it is, or turns it off. It gets quieter while someone speaks, and
  fades out while [shared music](#shared-music) plays.
- **Who may** set it: those who can change the channel's sound.
- **Needs:** sounds that we make ourselves, or with a licence that lets us pass them on.
- **Left out:** the group's own long recordings.

### Shared music

One queue for a voice channel. People add songs, change the order and vote to skip. It keeps
everyone in step as [watching together](https://github.com/Sinoffate/null9/pull/530) does.

- **The app asks each person before they first listen,** because Plex and the owner of the Plex server learn
  who listens. Without a yes it contacts nobody.
- **Starting the music** needs the same permission as starting a video to watch together. After that,
  everyone who listens can add songs, move them, pause and vote.
- **A skip** takes more than half of those who listen. Whoever added a song can skip it alone, and so
  can someone who may take people out of the channel.
- **The Plex token** follows the same rules as for [what is new on Plex](#now-on-plex).

What each service allows, read on 30 December 2026:

| From | Can it work? |
| --- | --- |
| **Plex music** | **Yes, as the first source.** Each person's app plays its own copy, with their own Plex account that can open the library. [Plex's page on its pass](https://support.plex.tv/articles/requirements-for-remote-playback-of-personal-media/) says that music in its own music app needs none. It does not mention other apps |
| **YouTube** | **Only as a video that people can see.** YouTube [forbids](https://developers.google.com/youtube/terms/developer-policies) taking the sound out of a video, and playing from a player that is not on the screen the person is looking at. So a YouTube song opens the player from watching together, and stops for whoever hides it, such as someone in a game |
| **Spotify** | **No.** Its [rules for apps](https://developer.spotify.com/policy) forbid playing to several listeners at once, combining Spotify with another service, and mixing it with other sound. Apps in its development mode are also limited to [five people](https://developer.spotify.com/blog/2026-02-06-update-on-developer-access-and-platform-security) |

- **For Spotify, the project owner agreed on its own
  [Jam](https://support.spotify.com/pg/article/jam/):** someone starts one in Spotify and posts the link in Null9. The music plays in Spotify's app. Everyone who joins
  from afar needs Premium. Null9 needs no new part for that.
- **Each person sets how loud the music is.** It gets quieter while someone speaks.
- **The server** keeps the queue, and never the music. It can read the titles that people
  add, and the app says so.
- **Needs:** the server's record and the Plex part of
  [#529](https://github.com/Sinoffate/null9/issues/529).
- **Left out:** uploading songs, because whoever runs the server would pass on copies.
- **Works today:** one person can share the sound of a program with everyone.

## What Security answered

On 30 December 2026, in [#549](https://github.com/Sinoffate/null9/pull/549) and
[#672](https://github.com/Sinoffate/null9/pull/672), `security-engineer` agreed to these, with conditions
that are in the parts above:

- The two separate programs in [0.5.2](#052-home-server), and picking a listed game server by number.
- A restart without asking for the password again.
- Each person's app reading [what is new on Plex](#now-on-plex) with their own sign-in.
- Storing [group stats](#group-stats) for people who joined in.
- [A day of the year](#celebrations) without asking for a birthday.
- A [whiteboard](#whiteboard) that the server can read.

Not known yet:

- **Plex's current terms** could not be opened from here. Someone reads them before anything of Plex
  is built, as #530 says.
- **Nothing was tried.** What this page says about other services comes from their own pages and from
  the Minecraft wiki.
