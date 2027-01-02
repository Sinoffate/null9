# Where things go

**Asked for by the project owner, 2026-12-30:** "Please make sure that the UI remains clean and
usable and every new feature that we have planned out here goes into a location in the app that
makes sense."

About a hundred features are planned. This page gives each of them one place, and sets how much a
place can hold. The rules and places are proposals by `ux-engineer`. Where an older design page
says something else about where a feature is found, this page counts, and the pull request that
builds the feature corrects the older page.

## Rules

1. **Nothing is added to the main window for one feature.** A new feature joins a place below. A
   new button, line or page outside of them needs a word from `ux-engineer` on the issue first.
2. **One home.** A feature has one place where people learn to find it. A hotkey, a command or a
   right click can be a second way, never the only one.
3. **Where the need comes up.** What is about a message is at the message, about a person at the
   person, about a call in the call. Settings hold only what is chosen once.
4. **Nothing to show, nothing there.** A line, tab or button stays away while the server doesn't
   have the feature, the person may not use it, or it is empty and someone else has to fill it.
5. **A full place is grouped, not stretched.** Each place has a limit. Whoever would go over it
   moves something into a group in the same pull request. Some places are full from the start, so there
   this comes first.
6. **Mute, deafen, leave, "Encrypted" and warnings** never move and are never covered.
   On a phone, mute, deafen and leave stay in view on every page opened from a call, and a
   sheet from the bottom ends above them. The one exception is
   [car mode](third-calls-and-streams-screens.md#car-mode), which has only two buttons and no "Deafen".
7. **Quiet unless it is for you.** Yellow is for what waits for this person. Everything else is
   muted text or nothing.

## The places

| Place | What belongs there | Limit |
| --- | --- | --- |
| [Top bar](#top-bar) | What is about all servers | The 5 that are planned |
| [Lines above the channels](#lines-above-the-channels) | Pages of a server that people open often | 6 lines |
| [Top of a channel](#top-of-a-channel) | Buttons about the open channel | 4 buttons |
| ["Kept here"](#kept-here) | What a channel collects | 5 tabs, with "More" as the fifth |
| [The plus](#the-plus-in-the-message-box) | What someone can put into a chat | 10 entries |
| [Menu of a message](#menu-of-a-message) | What someone can do with it | 10 entries and 2 groups |
| [Menu of a person](#menu-of-a-person) | What someone can do with them | 10 entries and 3 groups |
| [The page of a call](#in-a-call) | What everyone in the call sees | 5 buttons, 1 row of signs, 1 large thing |
| ["Activities"](#activities) | What people in a call do together | 3 groups of 5 |
| ["More" in the call panel](#in-a-call) | What is about oneself in this call | 10 entries |
| [The picture of a stream](#on-a-stream) | What a viewer does while watching | 7 buttons |
| [Null9 settings](#null9-settings) | What is chosen once, for oneself | 4 headings |
| [Settings of a server](#settings-of-a-server) | What is chosen once, for everyone | 5 headings |

**The test for the main window:** at 1280 by 720 in the compact spacing, in a call, with everything on this page turned on
and no favorites, the first voice channel is in sight without scrolling. Joining a call scrolls the list, so that one's
own channel and the first people in it are in sight, also while the call panel asks something.

## Top bar

Servers, "Add a server", then "Catch up", "Search", "People", "Settings" and the person's own
picture. The sign for streamer mode is there only while it is on.

| Feature | Where |
| --- | --- |
| Quick switcher | "Search", Ctrl+K, and "Jump to a channel or person" on the empty search page |
| Catch up | The tray |
| Your own tasks, messages kept [for later](better-chat-screens.md#unread-and-for-later), reminders, drafts and scheduled messages | Tabs in Catch up |
| [Who can help](better-chat-screens.md#who-can-help) | The tab "Can help" on "People" |
| Host an evening, make a server (also a [ready-made one](easier-start-screens.md#ready-made-servers)), move in from Discord or TeamSpeak | "Add a server". Moving into a server that exists is on its "Server" page |
| Sign in with your own login | The form for joining a server |
| Welcome page and message of the day, to read again | The menu of the server's tab |
| Theme for this server | The menu of the server's tab, which leads to "Look" |
| Being the [stand-in](stand-in-screens.md), and taking a server back | The menu of the server's tab, only for those whom it concerns |

## Lines above the channels

![Every planned page as lines of its own, and the same pages put together](desktop-lines-before-after.png)

Without this rule, the plans add up to more than ten lines above the first channel. They become
these, in this order:

| Line | Tabs on its page | Beside it |
| --- | --- | --- |
| Streams | | How many are live. Planned streams are on its page, below those that are live. Under "Ended", one's own have [how it went](../streams.md#how-a-stream-went) |
| Threads | | Unread, and mentions in yellow |
| Events | Events and game night votes, Tournaments | When the next one starts that the person said yes to |
| Games | Shelf, Servers, Club, In common | How many play on the servers |
| Plex | New, Requests | What is new |
| Memories | Photos, Quotes, Stats | |

- **The tabs of a page** follow rule 4. A page with one tab has none, and takes that tab's name. With
  only game servers, the line says "Game servers". Plex has "New on Plex" and "Requests on Plex" then, because
  "Requests" alone means private messages.
- **Events has one button,** "Plan", with what the person may plan: an event, "Find a time or a game", a tournament, a stream. Planned streams
  are listed there too, with a mark. Their home is the Streams page.
- **The page remembers** which tab was open last. Links, search and commands lead to a tab directly.
- **Shared saves** are in the entry of their game on the shelf. So are its notes, its mods, the choice
  to post its updates in a channel (patch day), the journal of a campaign, and a [map with pins](mods-maps-and-seasons-screens.md#pins-on-a-games-map).
- **People can hide a line** for themselves, with "Arrange the app". It is then still in "Search".
  "Moderation" and "Direct messages" can't be hidden, because they say what waits for the person.
- **"Something broke"** is also on the page of game servers, beside a server that doesn't answer.

Below them come these parts. Each can be closed like a group of channels, and the device remembers it:

1. **Direct messages,** with "Friends", at most three conversations, and "All conversations". The open one
   comes first, then unread ones, then recent ones. Unread ones that don't fit are counted at "All
   conversations". The heading
   counts new messages and requests while it is closed.
2. **Moderation,** which is closed at first. Its heading has the number of new reports, and of people who
   [wait to join](new-member-screens.md), in yellow, and "Lockdown until 15:20" while one is on, so that closing it hides nothing urgent.
   [History, warnings and notes](member-history-screens.md) are on "People".
3. **Favorites,** if there are any.
4. **The channels.** A channel that belongs to a linked server has a mark. What broke stands
   first, under "Broken now", with its text and voice channel, while it is open.

What stands with a voice channel in the list is its line of what is going on, and the people with
[their signs](everyday-call-screens.md). The mood, the pet, the timer
and the music are only on the page of the call.

A group of channels can hold other groups, one level deep. "Make a group in" and "Move to a group" are
in the menu of a group's heading.

**On Android** the order is the same.

## Top of a channel

At most four buttons, from the left: "Open beside" where there is room (on a phone, "People"), "Kept here",
"Notifications" and "Channel settings". The menu of the channel in the list has the same, and "Add
to favorites".

| Feature | Where |
| --- | --- |
| Mute a channel | "Notifications" |
| Slow mode, who can knock, the pet, the background, the mood, codec, jam mode, how long messages are kept, news from a feed, `@ai`, GitHub posts, forms, [suggestion box](better-chat-screens.md#suggestion-box), "Save a copy" | Channel settings |
| "Fill in the form", in a channel that has one | Above the message box, in the one line that slow mode and who is typing share |
| Hide or report the background | The menu of the channel, in the list or on its name at the top |
| News of games | The page "Game news" of the server. "News from a feed" has a line that leads there |
| "AI allowed here", a press on it explains it | Beside the name of the channel. On Android, below it |
| What is going on in a call | Below the title of the call's page |
| Knock | On the page of a channel that the person can't join |
| Join in car mode (Android) | The menu of a voice channel |

### Kept here

One button, with a pin as its sign, opens one panel at the side, where threads and people stand too. On
Android it is a page. Without this, a text channel would have up to eight buttons at its top.

| Tab | When it is there |
| --- | --- |
| Pins | Always in a text channel |
| Files | Always in a text channel. Files, links and voice messages |
| Tasks | Once there is one |
| Decisions | Once there is one |
| Counters | Once there is one, also in a voice channel. [Goals](evenings-and-goals-screens.md#goal-of-the-week) are in it too, and it is called "Goals" or "Counters and goals" by what is there |
| Notes | Once there is one, from step 6 |
| Costs | In a text channel, only for people on a list of [shared costs](mods-maps-and-seasons-screens.md#shared-costs). Nothing tells the others that there is one |
| Boards | In a voice channel, once one was kept |

- A voice channel without anything kept has no such button.
- **A private conversation** has none either. Its files are in "Details", because they would be the only tab.
- **"Make wider"** gives the panel the room of the channel, for many pictures or files. Closing it goes
  back to the same message.
- **The channel of something that broke** has "Timeline" as its first tab, and no counters.
- The panel opens on the tab that was used last in this channel.
- **With more than 5 tabs,** Pins, Files, Tasks and Decisions stay, and the rest is behind "More". If one of those was
  used last, it is open, and "More" has its name, or the name stands above the content if it has no room. "Timeline" stays first, and what no longer fits goes into "More" too.

## The plus in the message box

The box has at most four buttons: the plus, emoji, a voice message and "Send". GIFs are a tab beside
emoji, and [stickers](sticker-screens.md) another. In the plus, with a line between the groups:

1. Add files, Take a screenshot
2. Make a poll, Ask for players, Find a time or a game, [Give away a key](mods-maps-and-seasons-screens.md#give-away-a-spare-key)
3. Add a time, Hide as a spoiler
4. Keep in this channel: a group with Add a task, Add a counter, Set a goal and Write down a cost
5. Something broke…

That is 10 entries, so the plus is full. The next new one needs another group.

"Find a time or a game" opens one window with two tabs: "When are you free?" and the vote on games and times. Without the
permission to plan events it has no tabs, and is called "Find a time".

What is typed has no button: diagrams, formulas, `/roll 2d6`, `@ai` and your own [short commands](better-chat-screens.md#short-commands). A "/" at the start of a message lists
those. A pasted [table](better-chat-screens.md#tables) stands above the box. A long paste becomes a file by itself, and stands above the box with its name to type over and "Keep it as text". A file that is too large for the
server offers to go directly to the other person, in the same window as other files.

## Menu of a message

React, reply, copy, mark as unread, edit, pin, report and delete stand in the menu itself. "What it said before" joins them for a message that has
[earlier texts](better-chat-screens.md#what-it-said-before). A file has its versions in its own menu. What takes a message somewhere is
in one group, **"Keep"**: "Put on the wall" and ["Make a sticker"](sticker-screens.md) for a picture, "Save as a quote", "Make a task", "Mark as decided",
"Save as a short command" for your own message in a channel, "Keep for later", and from step 6 "Remind me".
While something is broken, its channel has "Add to the timeline" there too.

## Menu of a person

Profile, message, poke, the volume and "Report" stay in the menu itself, and so does "Pass the controller" for
someone who watches the person's own stream. A button beside the volume tunes the voice. Three groups take the rest:

- **"Only for you":** add to favorites, your own name and note, tell me when they go live, pokes and
  whispers off. The name of the group says what they share: nobody else learns of it.
- **"Roles and badges":** roles, "Give a badge", and "Why can they do this?". Without the
  permission to give badges, it is called "Roles".
- **"Moderate":** history and notes, warn, mute, stop the camera, lower their hand, move, take out of the call, turn off the join sound, time
  out, turn off their banner, remove, ban. It is there only for people who may do one of these. With just one, that entry
  stands in the menu itself.

Badges, the banner and the frame show in the profile.

## In a call

The page has five parts, from the top. None of them grows into another.

| Part | What it holds |
| --- | --- |
| **Title** | The name, the line of what is going on, "Kept here" and the settings |
| **One row of signs** | Who directs the streams, timer, run timer, whose turn, who picks next, who is next in from the waiting list, music, counters, raised hands. What doesn't fit is behind "2 more". A press on a sign opens the rest of it. A counter has its plus in the row |
| **One large thing** | A share, a camera, watching together, a whiteboard, a game, the wheel, a pull request or a terminal. Others that are open stand as small tiles, as with several shared screens |
| **The people** | With the pet in the free corner, if there is room |
| **Five buttons** | Microphone, Speaker, Raise hand, Be right back, Activities |

What asks this person for an answer stands in the call panel, one at a time, in the order of [everyday
calls](everyday-call-screens.md#rules-for-these-screens).

| Button | What it opens |
| --- | --- |
| **Microphone** | The choice of microphone, [night voice](fourth-calls-and-streams-screens.md#night-voice), and a voice effect |
| **Speaker** | The choice of speaker, how loud the mood and the music are, and "Place people around you" |
| **Activities** | What people do together, [below](#activities) |
| **Camera,** in the call panel | The window "Your camera" before it turns on, with the choice of camera and [what is behind you](fourth-calls-and-streams-screens.md#what-is-behind-you). "Change camera" opens it again |
| **Share,** in the call panel | A screen or window, a terminal, a pull request. The window also has [a part of the screen](fourth-calls-and-streams-screens.md#a-part-of-your-screen), the camera in the picture, who is told, and a counter or run timer on the stream |
| **More,** in the call panel | Raise hand, be right back, sleep timer. Type to talk, soundboard. "Talk to a few", with step aside and whispers. Priority speaker. Record |
| **The ping,** in the call panel | The details of the connection, and "Find out why it sounds bad". For as long as it lasts, [changing networks](fifth-calls-and-streams-screens.md#changing-networks) is there instead |

- **One's own share** has the pause card, the zoom and, for a part of the screen, "Move the frame" beside "Stop", and hotkeys for the first two.
  How much it sends is a line below the encoder, also for a stream without a call. The rest is behind [the details icon](main-screens.md#the-details-of-a-stream).
- **Who may point on one's own share** is a button beside each viewer, in the list that "3 viewers" opens. While somebody may, [the call panel](sixth-calls-and-streams-screens.md#pointing-on-a-shared-screen) has "End it", and on Windows "Let them click too".
- **"Take the call with you"** is a question on the other device, where the call panel would be.
- **Beside an open side panel,** "Raise hand" and "Be right back" show only their icons, with the words in the
  tooltip and for screen readers. "Dice and turns" opens in that panel.
- **On Android** the row above the call panel is Camera, Share, Raise hand, Be right back and "More". "More" starts
  with "Activities", "Microphone" and "Speaker", and holds the rest under the same names, and "Car mode" after the sleep timer. It is full with these.
- **For one thumb,** mute, deafen, "More" and leave stand in [the corner that the person chose](fifth-calls-and-streams-screens.md#a-call-with-one-hand), on every page opened from the call.
- **[What a call took from the battery](sixth-calls-and-streams-screens.md#what-a-call-took-from-the-battery)** is behind the ping during a call, and one muted line on the page of the channel afterwards. On a phone only.
- **"Talk to a few"** is there for someone who may use both of its entries. With only one, that one stands in "More" itself.

### Activities

![The window for activities in a call](desktop-activities.png)

"Game night" was the name while it had four entries. With games, a board and watching together, it
becomes "Activities", a small window with three groups. On Android it is a sheet from the bottom, which ends above
the call panel.

| For the evening | Play | Together |
| --- | --- | --- |
| Ready check | Dice and turns | Watch together |
| Spin a wheel | Small games | Whiteboard |
| Split into teams | Secret roles | Music |
| Timer | Prediction | Counter |
| Run timer | Pick and ban | Direct the streams |

- **A new thing to do in a call** goes here, and nowhere else. All three groups are full now, so the next one joins an entry that exists.
- **"Direct the streams"** is for the one who [directs](fourth-calls-and-streams-screens.md#director). Following is in the row of signs, and then above the picture.
- **"Ready check"** has the choice to [compare mods](mods-maps-and-seasons-screens.md#same-mods), on its card. The mods of a game on the shelf lead there too.
- **"Split into teams"** has ["Waiting list"](evenings-and-goals-screens.md#waiting-list-for-a-full-team) as its second tab.
- **["Your evenings"](evenings-and-goals-screens.md#one-press-for-game-night)** is a line above the groups, once someone saved one. "Save this as an evening…" is at the bottom.
- **"Spin a wheel"** has "Who picks next" as its second tab. **"Small games"** has a line each for four in a row, the quiz with
  both ways to play it, and bingo.
- **Someone who streams without a call** has the same button beside the preview of their own stream, with only prediction,
  bingo, counter and run timer.
- What can't be started now is dimmed, with the reason.
- **Whatever runs** has its own way to stop it, in the row of signs or on the large thing.

## On a stream

| Where | What |
| --- | --- |
| **Below the picture** | Volume, 10 seconds back, clip, react, more, own window, full screen. Until "More" is there, [only the sound](watch-screens.md#only-the-sound) stands beside the volume |
| **In place of the picture** | One line for each stream of which only the sound goes on |
| **"More"** | Draw on it, only the sound, a lighter picture, cast, details, hide what lies on the picture |
| **On the picture** | One corner that the person who streams picks, for a counter and the run timer together. Reactions float up at the other side. A warning always wins |
| **Above the picture** | One line at a time: [pointing](sixth-calls-and-streams-screens.md#pointing-on-a-shared-screen), then following a director |
| **Beside the picture** | The chat, and above it one open block, a prediction or bingo. If both run, the second is a single line that opens with a press |
| **Above the picture** | That this person may [point at it](../watch-keys.md#pointing), and "Stop pointing" while they do. In full screen it is a small sign among the controls |
| **In the list of viewers,** for whoever shares | "Let them point" beside each one. "End it" is then in the call panel, or beside the preview of a stream |

A clip goes where the person sends it: into a channel, or on the photo wall.

## Null9 settings

The pages stand under four headings, and new features join a page that exists. Above them is [the box that finds a
setting](help-and-reports-screens.md#find-a-setting), also in the settings of a server. Below them, after a line, is [Help](help-and-reports-screens.md#help).
It stays in view while the pages scroll, and is also there before signing in. "Show the tour", [telling us what went wrong](help-and-reports-screens.md#tell-us-what-went-wrong) and what you told the host are on it.

| Heading | Pages | What joins them |
| --- | --- | --- |
| **You** | Account, Profile, Status, Direct messages, Verified people, Short commands | Direct messages: who may write to you, blocked people, your devices, connecting directly. Profile: name effects, frame, banner, your days to celebrate, badges, what you can help with, and who may quote you or show you in recaps and stats. Account: a copy of your data, the reports you sent, the warnings you got, tying it to the host's own login |
| **Talking** | Voice and sound, Soundboard, Whispers | Even voices, microphone alerts, voice effects, sound packs, a device for each kind of sound, the button on a headset, [a ringing phone](fifth-calls-and-streams-screens.md#after-a-phone-call), car mode, and "Find out why it sounds bad" for when there is no call |
| **Playing and streaming** | Games, Streams, Streamer mode, Overlay, Control pad | Games is today's "Activity", with your games and the settings for each game. Streams: the pause card, apps that cover your screen, and on a phone the [small picture](sixth-calls-and-streams-screens.md#the-small-picture-on-a-phone) and what closes when it saves battery. Control pad: [programs on this computer](fourth-calls-and-streams-screens.md#programs-on-this-computer), with a link from "Hotkeys" |
| **The app** | Look, Notifications, Hotkeys, Files, Start and window, Updates | Files: reading the words in pictures. Look: first [the switch "Keep it light"](sixth-calls-and-streams-screens.md#keep-it-light), then easier reading with the [colors of signs](mods-maps-and-seasons-screens.md#signs-without-color), the backdrop with the [seasons](mods-maps-and-seasons-screens.md#seasons), a theme for each server, interfaces, big screen, arranging the app (on a phone also the call buttons for one thumb), day and night themes, the language, what others may show you (backgrounds, pets, effects). Notifications: quiet hours, read messages to me, whom you follow, the widget. Start and window: [where Null9 starts](fourth-calls-and-streams-screens.md#where-null9-starts). On a phone it is "Start". Updates: patch notes, feature list, debug log, [what to try in this version](help-and-reports-screens.md#what-to-try-in-this-version) with its dot beside "Updates", and a second way to telling us what went wrong |

The only new pages are "Profile", "Direct messages", "Short commands", "Overlay" and "Control pad". "Extensions" gets one under "The app" when they come.

## Settings of a server

"See it like this" stands beside "Save" on the pages "Roles" and "Channel permissions", and in the permissions of a channel.

| Heading | Pages | What joins them |
| --- | --- | --- |
| **Server** | Server, Welcome, Emoji and GIFs (with stickers: "Emoji, GIFs and stickers") | Server: the channel for celebrations, what takes up space (an entry of its own for people who may delete messages but can't open "Server"), move in, and "If you are away" for the owner. Welcome: [rules to accept, approval and the time before writing](new-member-screens.md), the page, its questions, the message of the day |
| **People** | People, Roles, Channel permissions, Invites, Badges | People: members, who waits to join, who is banned. Invites: picture code, guest pass |
| **Safety** | Reports, Lockdown, Rules for messages, Log | Rules for messages: [the automatic ones](message-rule-screens.md), how long messages are kept on the whole server, and whether earlier texts are kept |
| **Connections** | Game servers, Game news, Plex, Linked server, Bots and webhooks | Each only where the host set it up. Game news: every game whose updates are posted (patch day). The menu of a game on the shelf leads there |
| **This machine** | Accounts, Health, [Problems](help-and-reports-screens.md#problems), Backups, Spare server, Updates | Only for accounts that can host, and the same from every server on the machine. Accounts: [all accounts, the reports that only hosts can read, and what hosts did](host-account-screens.md). Updates: the restart notice, the check before an update. Health: the host's own AI, whether game news is on, "How people reach it" with [Check my setup](easier-start-screens.md#check-my-setup) and the home network, and "If you can't look after it", a page to print |

## In the other interfaces

An interface shows new things only through what it has already, so that none of them has to be
drawn again for each feature:

- **Pages** open in the normal view. Each line above the channels has a command, and each tab too:
  `/events`, `/games`, `/servers`, `/plex`, `/memories`, `/catchup`.
- **"More" and "Activities"** are one list each in the code, like the call buttons today. An
  interface places the two buttons, and gets every new entry by itself.
- **Signs beside a name** come from one list too.
- **What needs an answer** comes through the shared notices above the interface.
- The large thing of a call opens as a shared screen does there.

## Outside the main window

| Feature | Where |
| --- | --- |
| The end of one's own stream | A line where the running stream was. It goes by itself with the next one |
| Celebrations, recaps, patch day, news, live alerts | A message or a notification. The page above says where each is turned on |
| Overlay, control pad, big screen, the Android widget | Their own surface, with the settings above |
| The control pad on a phone | A card at the bottom, where the call panel would be, while the computer is in a call and the phone is not |
| A badge someone gave you | A small notice with "Look at it", and your own profile. No window opens by itself |
| Several Null9 addresses at once | Each server is a tab in the top bar, whatever its address. "Add a server" adds one |
| Forum channels | A third kind of channel, in the list like the others. The kind is chosen when a channel is made |
| Restart notice, and the offer to [keep it light](sixth-calls-and-streams-screens.md#keep-it-light) | The shared notices at the top of the window |
| The [first tour](main-screens.md#the-first-tour) | A small card beside what it points at, once for someone new. Nothing else points at places this way |

## For a pull request that adds a feature

- [ ] It is in the place that this page names, and nowhere else.
- [ ] The place is still within its limit.
- [ ] Without the permission, on an older server and when empty, nothing of it shows.
- [ ] The other interfaces reach it.
