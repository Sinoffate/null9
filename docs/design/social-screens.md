# Screens for messages and cameras between friends

**Status:** Proposals for release 0.5.0
([#472](https://github.com/Sinoffate/null9/issues/472)). The project owner has not seen them
yet. A few points of [direct messages](#still-open-for-direct-messages) are open too.

The rules from [main screens](main-screens.md) and
[encryption status](verify-screens.md) hold here too. Until 0.4.0 is out, all of this is
behind the switch "Try what is coming in 0.5.0", which only test versions have.

## Cameras in calls

For [#473](https://github.com/Sinoffate/null9/issues/473). Three rules stand above the rest:

- **Nobody is seen by accident.** The camera is off in every new call, and only the person
  turns it on, after seeing their own picture.
- **It is always clear that it is on,** and turning it off is one press away on every screen.
- **Voices come first.** Cameras give way before shared screens do, and both before sound.

### Turning it on

![The person's own picture, before anyone else sees it](desktop-camera-preview.png)

"Camera" opens this window. Nothing is sent before "Turn on camera".

- It opens every time, with the camera used last. The camera stops when the window closes
  without turning it on.
- The keyboard starts on the choice of camera, so that a second Enter sends nothing. Escape
  cancels.
- **Mirrored** is only the person's own picture, here and in the call.
- Someone who may not use a camera in this channel has the button disabled, with "You may not
  use a camera here" as its tooltip and for screen readers. On an older server, the button is
  not there.
- If the server allows only so many cameras in a call and none is free, the window says "This
  call already has 10 cameras", with the server's number, in place of "Turn on camera".
- The call panel now has two rows. "Camera" and "Share", which send a picture, stand above
  "Mute", "Deafen" and "Leave". Those three get wider, and Leave stays in its corner. With
  large text, the words of both rows go below the icons, as they do today.

### In the call

![Five people in a call, three of them with a camera](desktop-cameras.png)

- **While the camera is on,** the call panel says "Others see you" in every view and
  interface, and the button is yellow and says "Stop camera". It stops for everyone at once,
  without a question.
- **Tiles** have the shape of a screen and the same size as soon as one person has a camera.
  Without any camera they look as before. Someone without one keeps their picture.
- **Nobody moves or grows because they talk,** and people keep their order when a camera goes
  on or off. Someone who talks has a yellow ring and the bars beside their name.
- **The name** stands on a dark plate, so that it can be read on any picture. After it come the
  same signs as in the list: muted, deafened, recording, priority speaker. A tooltip and the
  screen reader have the words. Warnings about a device stay in words, in coral, on the plate.
- **The whole picture shows,** never cut off. A phone held upright leaves the sides empty.
- **A click on a tile** makes that camera large, as with [several shared
  screens](watch-screens.md#watching-several-at-once), with the same buttons for a window of
  its own and full screen. "Show all" goes back.
- **More people than fit** scroll. The app receives only the cameras that are on screen, and
  asks for a picture no larger than the tile.
- **The menu** of someone's tile is their usual one, with "Hide this camera" in addition. That
  of the person's own tile has "Change camera" and "Stop camera". A new camera is first shown
  in the window above, while the old one goes on. That window begins with another camera than
  the one in use.
- **Who has a camera on** shows in the channel list too, as an icon with the tooltip "Camera
  on". People outside the call see the icon, and never the picture.
- **No sound and no message** when someone turns theirs on. The app says the person's own "Your
  camera is on" and "Your camera is off" to a screen reader.

![Cameras in a row below a shared screen](desktop-cameras-share.png)

With a shared screen, the tiles stand small below it or beside it, wherever the screen gets
larger. The row scrolls sideways if it is too long.

People who only watch a share see no cameras, and nobody has to think of them before turning
one on. A recording of the call holds no cameras. Nobody can stop someone from filming their
own screen, so the app promises nothing about that.

### Not wanting to see cameras

- **"Hide cameras"** at the top of the call hides all of them for this person and receives
  none. The button then says "Show cameras". The device remembers it for every call. The
  others don't learn of it.
- "Hide this camera" is about one person, until the call ends.
- **A phone on mobile data** loads none until someone presses "Show cameras", which holds for
  that call. "Load cameras on mobile data" in the settings changes that.

### What can stand in a tile

![Six tiles: checking, a problem, paused, hidden, not loaded, and a phone held upright](desktop-camera-states.png)

| When | The tile | The call panel |
| --- | --- | --- |
| Until the camera passes the check | "Checking encryption" | "Checking encryption" |
| Not passed after 5 seconds | "Problem with Mako's camera", in coral. It never shows the picture | The same words, before "Encrypted" |
| The person's own camera does not get through | "Problem with your camera", with "Nobody sees it" | "Problem with your camera". "Others see you" becomes "Your camera is on" |
| The voice of the call suffers | "Paused, so that your call stays clear". It comes back by itself | |
| The connection of either side is lost for a moment | The person's picture, no old frame of the camera | "Reconnecting", if it is this device's |
| Hidden by this person | "You hid this camera", with "Show". On a phone only "Hidden", because the button for the menu is larger there | |
| Not loaded on mobile data | "Not loaded on mobile data", with "Show cameras" | |

A tile of someone in the call who is not in the encryption group can't exist, because the
[people in a call](main-screens.md#call) come from that group.

### When the camera goes off by itself

| When | What happens |
| --- | --- |
| Joining, moving or being moved to another channel | Off. The person turns it on again if they want |
| The connection was lost and came back in the same call | On again after the encryption check, as with a share, because the person never turned it off |
| The camera is unplugged or stops | Off, with "Your camera stopped". The app never switches to another one by itself |
| The permission is taken away, or a timeout begins | Off, with the reason. It stays off when the permission comes back |
| A moderator stops it | Off, until [a moderator allows it](#a-moderator-stops-a-camera) and the person turns it on |
| Null9 is minimized or in the tray on a computer | Stays on. The menu of the tray says "Others see you" and has "Stop camera" |
| Null9 leaves the screen of a phone, or the phone is locked | Off, with a message on coming back |

### A moderator stops a camera

Whoever may mute someone in a call also has "Stop their camera" in that person's menu, under
the same rules of rank. It holds until a moderator chooses "Allow their camera", like a mute.

- The server takes the camera away, not only the app. The moderator sees nothing that the
  others don't.
- The person reads "A moderator stopped your camera" in the call. "Camera" is disabled, with
  the same words as its tooltip and for screen readers. When it is allowed again, the camera
  stays off until they turn it on.
- Both are in the log of the server.

### When it does not work

![No picture, blocked by Windows, and no camera](desktop-camera-problems.png)

The call goes on in all of these. The window tries again by itself when a camera is plugged in
or the system's setting changes. On Android, a refusal leads to the app's page in the system
settings.

### Cameras on Android

![Before the camera turns on, cameras in a call, one of them large, and after coming back](android-cameras.png)

- **"Camera"** stands above the call bar on the page of the call, and under "More" elsewhere.
  The front camera comes first. "Turn around" changes to the other one, before and during the
  call.
- **The window with the own picture** ends above the call bar, so that mute, deafen and leave
  stay in reach. "Back" closes it, and so does a press beside it.
- **One camera at a time.** A second picture would come from the camera that others see. So
  while it is on, the menu of the own tile has "Turn around" in place of "Change camera", and
  "Test camera" in the settings says to stop the camera first.
- **"Others see you"** with "Stop camera" is a line of its own in the call bar, on every page.
  While the keyboard is open, it becomes one yellow button with an icon and the label "Stop
  camera".
- **Tiles** stand in two columns, or three when the phone is held sideways. A tap makes one
  large, and the others stand small below it.
- **Off when Null9 leaves the screen,** also for a moment. Someone who opens another app or
  puts the phone away shouldn't be filmed. The message on coming back has "Turn on again",
  which opens the window with the own picture first.
- People who hold a button to talk keep it at its place. The tiles above it scroll.

### Settings for cameras

"Voice and sound" in the settings gets a part "Camera":

- the camera, with a picture that only this person sees, after pressing "Test camera"
- the best quality to send: 1080p, 720p or 360p. 720p is chosen at first, and the server's own
  limit holds
- "Load cameras on mobile data", on phones
- a hotkey, which is empty at first. It opens the window when the camera is off, and stops the
  camera when it is on. So no key can put someone on camera by mistake.

### Cameras in the other interfaces

Each needs only a way in. "Camera" joins their call buttons, and the window with the own
picture opens above any interface. "Others see you" shows in all of them. The tiles open in the
normal view, with the usual way back. The command line gets `/camera`, which opens the window,
and `/camera off`.

### Keyboard and screen reader

- Tab goes through the tiles, and Enter makes one large. The menu key opens its menu. Escape
  goes back to all.
- A tile reads as one sentence, such as "Mako, camera on, talking". The picture has no other
  text, because the app can't know what is in it.
- With reduced motion, tiles change place without moving, and the ring for checking stands
  still. The cameras go on.

### What cameras need

| From | What |
| --- | --- |
| The server | A permission to use a camera, for the server and for a channel |
| | A limit for cameras in a call and for their size, and the reason when it is reached |
| | Who has a camera on, live, for everyone who may see the channel, as for shares |
| | Taking the camera away within about a second when the permission goes, or a moderator stops it |
| | Who may stop someone's camera, and whether it is stopped, as for a mute |
| | Whether it knows cameras, so that the button is not there on an older one |
| The call | For each camera: whose device it is, and whether it is being checked, passed, failed, paused or not received |
| | Choosing which cameras to receive, and how large |
| | The person's own picture, before anything is sent |
| | The camera stops at the device when it is off, so that its light goes out |

**Agreed with `security-engineer`, 2026-12-30:** the icon outside the call follows the same rule
as the one for shares, and never comes with a picture. A moderator can stop a camera as
described [above](#a-moderator-stops-a-camera).

## A status

For [#475](https://github.com/Sinoffate/null9/issues/475). Someone is online, away or does not
want to be disturbed, and can add a line of their own.

### Choosing one

![The menu behind the person's own picture, with three choices](desktop-presence-menu.png)

It is in the menu behind the person's own picture, at the top right on every page, on Android
too.

| Choice | What it does | Ends |
| --- | --- | --- |
| Online | Notifications as usual | |
| Away | Others see it. Notifications still come | When the person chooses something else. Using the app does not end it |
| Do not disturb | No notifications, no message sounds and no ringing, on any device. Others see it | When the person chooses something else |

- The person's own picture at the top carries the sign, so that nobody forgets "Do not
  disturb".
- **A call goes on as usual** with "Do not disturb": voices, the sounds for joining and muting,
  and warnings about encryption or a recording. They belong to something the person is in.
- The choice counts at once. If it can't be saved, the old one comes back with "Your status was
  not saved. Try again".
- Without a connection, the three choices are disabled, with "You are offline" above them. An
  older server has none of this in the menu.
- **Nobody can seem offline** while they are connected, because calls and typing would show it
  anyway.

### Words of their own

![A window with an emoji, a line of text and a time](desktop-presence-words.png)

- "Write a status…" opens this window. One line of up to 128 characters, with an emoji if the
  person likes. Emoji of a server can't be used, because other servers don't have them.
- **"Remove it by itself"** offers never, after 30 minutes, 1 hour or 4 hours, at the end of the
  day, and "Choose a time…". It always shows the time. The first choice is 1 hour, because old
  words mislead. It ends only the words, not "Away" or "Do not disturb".
- **"Others see"** shows the row as it will be.
- Once there are words, the menu shows them in place of "Write a status…", with a cross that
  removes them.
- The count of characters that are left shows below 20. Longer text that someone pastes is
  kept, and "Save" waits until it is shorter.
- The words are plain text. Nothing in them is a link or a mention.

### What others see

![A profile with the status, the words and the game](desktop-presence-profile.png)

- **Signs** have a shape as well as a color, at the corner of the picture: a moon for away, and
  a bar in a circle for "Do not disturb". Someone who is online has none, because they stand
  under "Online" already.
- **In the list of people** the words stand below the name. They come before the game someone
  plays, because the person chose them. Both are in the profile. A line that is too long ends in
  "…", and the tooltip has all of it.
- **Someone who is offline** keeps their words, for example "On holiday", until these end or are
  removed. The moon and the bar are not shown then.
- **Nobody moves** in the list because of their status. Only people who are offline are dimmed
  and stand apart.
- **The profile** says the status in words, and until when the words hold. It never says since
  when someone is away.
- **In voice channels and beside messages** there is no sign, because the call has its own, and
  old messages would tell something about today.
- A screen reader reads "Orrin, do not disturb, Back after the exam" with the row. It does not
  announce changes.
- With large text, the words may take two lines.

### Settings for the status

![Choosing on a phone, the words, the list of people, and the settings](android-presence.png)

A page "Status" in the settings of the app:

- **"Show when you are away"** starts turned off, because it shares more about a person. When it
  is on, the app says "away" after 10 minutes in which the person used none of their devices,
  and "online" again with the first key, click or touch. Talking or watching something in a call
  counts as use. Someone who chose a status themselves keeps it.
- **"Do not disturb"** has no switch here. Others see it only if the person chose it in the menu.
  The page says that the switch under "Notifications" makes the app silent without showing it.
  Turning that switch off also ends the one that others see.

### A status in the other interfaces

They need nothing new to look at. The signs and words are in the normal view, one press away.
The command line gets `/online`, `/away`, `/dnd` and `/status` with the words. `/status` alone
removes them.

### What a status needs

| From | What |
| --- | --- |
| The server | For each person online: online, away or not to be disturbed. For everyone: the emoji, the words and when they end. Sent with who is online, to people who share a server |
| | The words end on the server too, without the app |
| | Whether "Do not disturb" may be shown, apart from the switch itself |
| | Whether it knows a status, so that the menu leaves it out on an older one |
| | "Away" by itself only once every device of the person says so |
| The app | How long the computer or phone was not used, read only on the device. Only "away" or "not away" is sent, and only if the person turned that on |

`security-engineer` agreed in #475 that "Show when you are away" starts turned off.
Nobody but the person can remove their words, because they belong to no single server. A
moderator can only remove the person.

## Pinned messages

For [#476](https://github.com/Sinoffate/null9/issues/476).

![The list of pinned messages beside a channel, and the menu of a message](desktop-pins.png)

- **Pinning** is in the menu of a message, for whoever may pin: "Pin to this channel", or
  "Unpin". It asks nothing. A message says "Pinned" or "Unpinned", with "Undo" for 10 seconds.
- **The pin button** at the top of every text channel opens the list, in the place where a
  thread or the list of people stands. That comes back when the list is closed. On Android it is
  a page of its own.
- **The list** has the newest pin first, with who wrote it, when, and who pinned it. Long
  messages show their first six lines. Files show their name, and pictures a small one, under
  the same rules as in the chat.
- **A click** on one leads to it in the channel, which marks it for a moment. A pinned reply
  opens its thread. The keyboard does it with Enter, and Delete unpins.
- **In the channel,** a pinned message has a small pin and the word "Pinned" beside its time.
  Nothing else announces a pin, and the channel does not become unread.
- **Empty:** "Nothing is pinned here", and for those who may pin, "Choose Pin in the menu of a
  message". **Not loaded:** "The pins could not be loaded", with "Try again".
- **Full:** with 100 pins, the app says "This channel has 100 pins, which is the most. Unpin one
  first", with "Show pins".
- Someone who may not pin has the list without the crosses.

| From | What |
| --- | --- |
| The server | The pins of a channel in order, with the message, who pinned it and when, and changes live |
| | Whether a message is pinned, with the message itself |
| | A permission for pinning, and the reason when a pin is refused |

## Polls

For [#477](https://github.com/Sinoffate/null9/issues/477).

![Making a poll](desktop-poll-make.png)

- **The clip in the message box becomes a plus,** with "Add files" and "Make a poll". Dragging
  files in and pasting them work as before.
- The window starts with two empty answers. Enter goes to the next answer and adds one after the
  last. "Send the poll" is off until there are a question and two different answers.
- **"Ends"** offers 1 hour, 4 hours, 1 day, 3 days, 7 days and 14 days, each with the time.
- It says who will see what people choose. A poll can't be edited, because votes would then
  stand for something else.
- What was typed stays until the poll is sent or thrown away, if the window is closed or the
  sending fails.

![A poll that has ended, and one that runs](desktop-poll.png)

- **Voting** is one press on an answer. Another press on it takes the vote back. With one choice,
  pressing another answer moves the vote. It counts at once and goes back if the server refuses.
- **The person's own answer** has a tick and a yellow border. The bar shows the share of the
  votes, and the number stands beside it.
- **Before voting,** the line below says "Everyone can see who chose what". Someone who may read
  but not write in the channel may still vote, unless the server says otherwise.
- **"6 people voted"** opens a list with the names under each answer.
- **Ending early** is in the menu of the message, for whoever made it. It asks first, because it
  can't be undone.
- **After the end** the answers can't be pressed. "Most votes" stands in words beside the one
  that won, or beside each if several did. Nobody gets a notification about it.
- A screen reader reads the answers as a group of choices: "Friday at nine, 4 votes, your
  choice". Changes by others are not read out.
- **Apps from 0.4** show the question and the answers as text, with "Update Null9 to vote".

| From | What |
| --- | --- |
| The server | A message with a question, its answers, one or several choices, and the end |
| | The votes with names, live, and one vote or a refusal for each press |
| | A text for older apps |

![Pinned messages, the menu for adding, making a poll and a poll on Android](android-pins-polls.png)

## Emoji of a server

For [#478](https://github.com/Sinoffate/null9/issues/478).

![A list with suggestions while typing, and the picker, which are never open together](desktop-emoji.png)

- **A new button** in the message box opens the picker. The one for reactions is the same. The
  emoji of the server stand first, then those that everyone has.
- **Typing `:` and two letters** opens a list, which works like the one for `@`. A complete
  `:name:` counts too.
- **In a message** they are as high as the line. A message of up to six emoji and nothing else
  shows them larger.
- **The name** shows as a tooltip and is what a screen reader and a notification say: "raid", not
  "picture".
- **Moving ones** stand still for people who turned off moving pictures or want less motion. They
  then move while the mouse is over them, or never on a phone.
- **A removed emoji** leaves `:name:` as text. A reaction with it stays, with the name in place of
  the picture. People can take theirs back, and nobody can add to it.
- **While a picture loads,** its name stands there in the muted color.

![Adding an emoji in the settings of a server](desktop-emoji-settings.png)

- "Emoji and GIFs" is a page in the settings of the server, for whoever may add and remove them. It says
  how many there are and how much of the space they use: "7 emoji, 1.2 of 50 MB".
- **Adding** takes PNG, JPEG, GIF or WebP. The app draws it again and shows it as large as in a
  message, on a dark and on a light background, before it is sent.
- The name comes from the file's name, and can be changed. It has 2 to 32 small letters, digits
  or `_`, with at least one letter, so that 10:30:15 is never an emoji. A name that is taken or
  too short is said below the field, and "Add" is off.
- **Renaming** happens in place, and old messages keep the picture, with the new name in the
  tooltip and for a screen reader. Copying gives the text as typed. **Removing** asks first and
  says that old messages keep only the name.
- **Full:** "The emoji of this server have no more space", in place of "Add emoji". The space is
  50 MB at first, and the host can change it. There are never more than 1000 emoji.

| From | What |
| --- | --- |
| The server | The emoji of a server with name, picture, who added it and when, and changes live |
| | The space used and allowed, a permission, and a reason when one is refused |
| | Reactions with an emoji of the server, which apps from 0.4 can pass over |

### GIFs of a server

- **"GIFs"** in the window of the emoji button opens the GIFs of the server, with a field to
  search their names. Pressing one sends it at once, and leaves what was being written.
- They are on the page "Emoji and GIFs" in the settings of the server too, with the same rules. The
  name comes from the file's name. **Removing** asks first and says that it also goes from messages.
- **In private messages** the emoji button has the emoji that everyone has, without those of a
  server. "GIFs" there has those of every server the person is on, one server at a time.
- **In a message** a GIF moves. A button on it holds it still or lets it move. All hold still while
  the person is in another app, and start still for people who want less motion.
- **Pictures don't load by themselves** if the person chose that. The window then shows names.

## Voice messages

For [#479](https://github.com/Sinoffate/null9/issues/479).

![Recording a voice message, with two others above](desktop-voice-message.png)

- **The microphone in the message box** starts recording. The box turns into a bar with the
  length, the level of the microphone, "Stop" and "Send". Nobody has to hold a button.
- **Above the bar** it says each time that whoever runs the server can listen to it, unlike a
  call.
- **"Stop"** leads to a bar with "Listen", so that people can hear it first. The bin throws it
  away at once if it is shorter than 5 seconds, and asks otherwise.
- **The end:** from 9:30 the bar says how much is left. At 10 minutes it stops and keeps what was
  recorded. Nothing is sent by itself.
- **Leaving the channel** stops the recording and keeps it there until the app closes. The
  channel has a small microphone in the list, as for text that was not sent.
- **In a call** the button is disabled, with "You are in a call, so your microphone is taken" as
  its tooltip. Joining one stops a recording and keeps it.
- **A microphone that is blocked or missing** leads to the same message as in a call.
- **"Attach files"** is the permission for it. Without it the button is not there.

Playing one:

- Nothing loads or plays by itself. The first press loads it.
- One plays at a time. It stops when the person opens another channel, and does not go on to the
  next one by itself.
- The line can be clicked or moved with the arrow keys, 5 seconds each. "1x" changes to 1.5x and
  2x, and the app remembers it.
- In a call, only this person hears it. It never goes into the call or into a recording of it.
- If the file is not what it says, there is "This voice message can't be played", and it can
  still be saved as a file.
- A screen reader reads "Voice message from Orrin, 42 seconds", then the button.

| From | What |
| --- | --- |
| The server | Nothing new. It is a file, and its name says that it is a voice message and how long. Apps from 0.4 show it as a file |
| The app | The chosen microphone and noise removal, without a call. No copy left on the disk |

![Choosing an emoji, the emoji of a server, recording, and listening before sending, on Android](android-emoji-voice.png)

## Sharing a screen from Android

For [#474](https://github.com/Sinoffate/null9/issues/474).

![Before the share, while sharing, after Android ended it, and what a viewer sees](android-share.png)

- **"Share"** stands beside "Camera" on the page of the call. It opens a page that says what
  others can see, before Android asks its own question. It comes every time.
- **Notifications** are the risk: Android leaves them out only [when a single app is
  shared](https://developer.android.com/media/grow/media-projection), from Android 14 on. The page
  says so. On an older version it leaves out the sentence about a single app.
- **While sharing,** the call bar has a line of its own with the viewers and "Stop", on every
  page. Pressing the number opens the list, as on a computer. Android shows its own sign too.
- **Android can end a share** by itself, with its own button or, from Android 15 on, when the
  phone is locked. On an older version Null9 ends it when the phone is locked, so that it is the
  same everywhere. A message says so on coming back, and the share button starts from the beginning.
- **Turning the phone** changes the shape of the picture without a break. Viewers see all of it,
  with empty sides.
- **No preview** of the own share on a phone, because it would show itself.
- **Refused in Android's question:** the page closes and nothing is said, because the person
  chose that.
- A camera and a share can be on together. The camera still goes off when Null9 leaves the
  screen, and the message on coming back says so.

| From | What |
| --- | --- |
| The phone | Whether Android can share a single app, and why a share ended |
| The call | The same as for a share from a computer: viewers, limits, "Take out" |

## Direct messages

For [#483](https://github.com/Sinoffate/null9/issues/483) and
[#484](https://github.com/Sinoffate/null9/issues/484). How messages are encrypted, stored and
sent is decided in [#470](https://github.com/Sinoffate/null9/issues/470). The screens follow
the design in [pull request 493](https://github.com/Sinoffate/null9/pull/493), which is still in
review.

### Finding a conversation

![A conversation of two, with the conversations above the channels](desktop-direct.png)

- **"Direct messages"** stands above the channels, in every server tab of the same address. It
  has at most three conversations. The open one has a place first, then those with something
  unread, then the last ones used. "All conversations" has the rest, with a search, and counts
  what is unread among them.
- **The heading** closes like a group of channels, and then shows the number of unread messages.
- **The picture of a person** has the sign of their [status](#a-status). A group has none.
- **Unread** is a number for every message, not only for mentions.
- In another interface, a button with an envelope in the bar at the top leads there.
- A conversation can stand [beside a channel](main-screens.md#two-channels-side-by-side).

### Starting one

![Choosing two people for a group](desktop-direct-new.png)

- "Message" in someone's profile and in their menu opens the conversation with them. The plus
  beside the heading opens this window.
- One person makes a conversation of two, and there is only one with each person. More make a
  group of up to 10, the person themselves included. The button says which it will be.
- The list has only people who share a server with this person. It does not say who can't be
  written to, because that would tell something about them.
- Nothing is sent before the first message, so nobody sees an empty conversation.

### Writing

- It is the chat of a channel, with formatted text, reactions, replies to a message, files and
  voice messages. Above a recording it says "Only Tess and you can listen to this." Threads and
  polls are not there.
- **"Private"** beside the name opens what stands at the start of every conversation: who can
  read it, and that the server knows who writes to whom, when and how much. It
  is not "Encrypted" with a tick for people, because nobody has compared anything yet.
- **A message** that waits for the connection says "Waiting". One that failed says "Not sent",
  with "Try again" and "Delete". One that was refused has only "Delete".
- **Deleting** says "It goes away on every device that gets the request. Someone may have kept a
  copy".
- **One that can't be read** says "This message can't be opened on this device". It never shows
  letters without meaning.
- **"Files" in the details** lists the files of the conversation that this device knows of, the
  newest first. Who sent one, and when, leads to its message. Voice messages are not in it, nor are
  files of someone this person blocked. A request has no list before it is accepted.
- **Search** in the top bar has a part "On this device" for conversations. The words are not
  sent to the server, and the page says so.

### Devices

![A device nobody confirmed, adding an own device, and one without older messages](desktop-direct-devices.png)

A device of someone else is in one of three states, and the app never turns one into another by
itself:

| State | In "Details" | In the conversation |
| --- | --- | --- |
| This person compared codes with it | "verified", with the sign from calls | Nothing |
| Another device of the same person confirmed it | "confirmed by their other device", without that sign | A quiet line, with "Look closer" |
| Nobody confirmed it | "not confirmed", in coral with a triangle | The warning, in place of the message box |

- **The warning** stops sending in this conversation, calls too, until the person decides. "Compare
  codes" opens [the same window as in a call](verify-screens.md#comparing-a-code-with-one-person).
  "Send anyway" is there only if they had never verified this person. If they had, comparing is
  the only way on. A screen reader reads the warning at once.
- It also stands in a new, empty conversation, before the first message, below the words on who can
  read it. Text that someone already typed is kept and comes back with the message box.
- **It goes away by itself** once a device that this person trusts says that the new one belongs to
  the same person. The quiet line takes its place, and a screen reader says "You can write to Tess
  now". Focus moves to the message box only if it was in the warning, and nothing is sent by itself.
- In a group, it names the person, and holds back the messages of the whole group.
- **"Details"** is the list of who can read the conversation, with every device. Below it stands
  what the server knows, in one sentence, with "More" for the whole list.

![Questions about own devices, signing out of the last one, and a message that may be missing](desktop-direct-own-devices.png)

- **Adding an own device** starts on one that is already in use, with "Is this new device yours?".
  After "It is mine", both show the same code. Both have to answer "It is the same", and the button
  waits a second, as in calls. "Not mine" and "It is different" end the new sign-in and offer to
  change the password. Until then, the new device shows "Waiting for your other device".
- **Starting over:** "I have no other device" on the new one says what is lost and what others will
  see. It asks for the password and the second step. The other devices, if there are any, show
  "Someone started over with your account", with "End that sign-in".
- **Older messages** come from the person's other devices, never from the server. A device without
  them says so where they would be. The device that let it in asks the question in the second
  picture, and shows how far the copy is. The new one shows that too, and says how many messages
  came. The question stays until it is answered. After "Not now", "Copy your messages to it" is
  still there under "Your devices". If a copy is damaged or gone, the new device says so and what
  to do. A lost connection needs nobody: loading begins again, and sending brings the question back.
- **Their files** come along if the person wants that. If there are any, "Copy your files too?" says how many and
  how large, with "Only messages" and "Messages and files". Then the old device counts them, as in "3 of 12 files", with
  "Stop". It says so when the rest waits for the new device. A file that didn't come says in its message that the
  server has it no longer.
- **"A device that you don't know can read this conversation"** is about a device under the person's
  own name. It stands in place of the message box in each conversation it is in, and a note at the top
  of every page leads there with "Look". Nothing is sent before "Remove it", or before both
  devices showed the same code.
- **When a device is ended,** the app names the devices that only that one had let in, and offers
  to end those too.
- **"This conversation is not private any more"** stands there when its list of people or devices
  broke a rule. "Go on here" has this device put back. A group also has "Start a new one".
- **Signing out of the last device** warns first, with the button in coral. On any other device,
  the question says that the messages stay on the others.
- **Without a safe place for keys** on a computer, "Direct messages" says what to install, in place
  of the conversations.

### A lost device and the locked backup

![Turning on the backup, its code, checking it, opening it, a new code, and ending a device](desktop-direct-backup.png)

![The backup code, opening a backup, its settings, and the own devices, on Android](android-direct-backup.png)

- **Ending a device** in the list of devices says what it does: it can't read anything new, and
  people this person writes with are told not to trust it any more. What was on it stays on it.
- **"Stop trusting"** does the same for a device whose sign-in has ended already. After a change of
  password, the app asks "Did someone else have one of your devices?" and leads to this list.
- For the others, such a device is one that nobody confirmed, if it comes back.

The backup is off until the person turns it on. The app offers it once, after their first private
messages, and it is always in the settings, under "Direct messages".

- **Turning it on** has three steps: what it costs, the code, and one group of the code typed
  again. The app picks the group. Before the third step is done, there is no backup.
- **The code** is always called "backup code", because the "recovery codes" are for signing in. It
  shows once. A screen reader reads it by group, one character at a time. "Copy" marks it as secret.
  Android then doesn't show it in a preview, and Windows keeps it out of its clipboard history and
  away from the person's other devices. Linux gets it like any other text. If copying fails, the app
  says so.
- **Typing it** takes small letters, and with or without spaces. A wrong one says "This code
  doesn't open the backup", and what was typed stays.
- **Bringing messages back** follows [starting over](#devices). It shows how far it is, and at the
  end "Your messages are back up to 12 December, 18:53", so that someone notices if newer ones are
  missing. Closing the window changes nothing, and the settings offer it again.
- **Deleting the backup** asks once more and says that nobody can bring it back.
- **A new code** is asked for when a device was ended, in a line above the conversations and in the
  settings, until there is one. It goes through the same steps, and the old backup is deleted
  only when the new one is complete.
- The question about signing out of the last device says whether there is a backup, and from when.
  The one about starting over only says that a code brings messages back: before that, the server
  tells this device nothing about a backup.

### When something is missing

- "A message from Tess may be missing" stands where it would be, in yellow. Pressing it says that
  the server or the connection may have held it back.
- "Messages from 18:40 to 19:10 can't be read on this device" stands for a time in which the device
  had a fault. There is nothing to press.
- When a conversation ends, because there is no server in common any more or an account is gone, the
  [one refusal](#who-may-write) takes the place of the message box. It gives no reason, because a
  missing reason would point to a block. What was written stays.
- When the server takes a device out, the line reads "The server ended the sign-in of a device of
  Tess's", never "Tess left".

### A group

![A group with the list of its people and devices](desktop-direct-group.png)

- **"Details"** lists everyone, with their devices and whether they are verified.
- **Anyone** in the group can add someone and rename it. A line says who did it. Whoever is added
  reads only what comes after that.
- **Whoever made the group** can take someone out, in the menu beside the name, after a question
  that says what happens. The list says "made this group" at their name. When they leave, it
  passes to the one who joined next, and a line says so. Everyone sees who did it. Whoever was
  taken out keeps what they already had and gets nothing new.
- **Leaving** asks first. The messages on this device then go too, unless the person chooses to
  keep them. The others see "Orrin left".
- "Empty it on this device" says that the others keep theirs.

### Who may write

![A request, someone who is blocked, and someone who can't be written to](desktop-direct-states.png)

![Choosing who may write, blocking, a group, and a locked phone, on Android](android-direct-more.png)

"Who may write to you" is a page in the settings, and "Block" is in the menu of every person.

| Choice | What happens with someone new |
| --- | --- |
| People I accept. Chosen at first | Their first message waits under "Requests". The notice says only "Someone wants to write to you", without a sound. Calls don't ring |
| Everyone who shares a server with me | It arrives like any other |
| Nobody new | They read "You can't write to Ann now" |

Friends are never new: they can write at once with each choice.

- **A request** shows the name, the username, the servers both are on, and when it came. The text is
  covered until "Show it" or "Accept", so that nobody can force words on someone. Showing it
  accepts nothing. Links stay closed, and files can't be sent yet.
- "Accept", "Delete" and "Block" are the only buttons. The other person learns nothing, and their
  message looks the same as any that was sent. They can send three until
  one is accepted. A fourth says "Priya has three messages from you already", also when the request
  was deleted.
- **Being added to a group** by someone new is a request too.
- **Blocking** says what it does before it happens. There is one list, for messages, calls and
  pokes. It can be undone in the conversation and in the settings.
- **One refusal** for all cases: "You can't write to Priya now". It is the same for someone who
  is blocked, for "Nobody new", without a server in common, and for an account that is gone. It
  comes equally fast. Someone who wrote with this person before may still guess the reason, so
  the app never promises that nobody will notice.
- **No sign of arrival or reading** shows for any message, because its absence would tell of a
  block. For the same reason, nobody sees who is typing before a request is accepted.
- **In a group** that both are in, messages of someone blocked are folded to "A message from
  someone you blocked", with "Show". They can still read the group, so blocking says that too and
  offers to leave. They can't add this person to a group.

### Calls

![Someone calls while this person is in a channel](desktop-direct-ring.png)

- The conversation has a button for a call and one for a call with a camera. The second one
  opens [the window with the own picture](#turning-it-on) first.
- **It rings** for 45 seconds on every device, and stops everywhere when one answers. The window
  stands above everything but takes no focus, so that a key meant for a game does not answer.
  Sounds and volume are with the other sounds in the settings.
- **Answering** joins with the microphone as in any call, and the window says so. "Answer muted"
  is there on a phone, and in the menu of the button on a computer. It never turns on a camera.
- **In another call** it says "You leave Workshop if you answer". During a share, answering asks
  as [a move does](main-screens.md#joining-a-voice-channel).
- **"Not now"** stops the ringing on all devices of this person. The caller sees "No answer",
  the same as when nobody was there.
- **The call itself** looks like one in a voice channel, with the name of the conversation in
  its place. Everyone in it can share a screen and use a camera.
- **In a group,** the call goes on while someone is in it, and the conversation shows "Call
  running, 3 people" with "Join". It rings once for each person.
- **Afterwards** a line says who called and how long. A missed one has "Call back".
- With "Do not disturb", nothing rings, and a missed call is a line in the conversation.

### On Android

![Conversations above the channels, a conversation, a call and a request](android-direct.png)

- A call fills the screen, also on a locked phone if Android allows it. Its buttons are as large
  as a thumb and stand apart.
- **A notice** never has the text, because only the open app can read it. It says "Tess, new private
  message", or "Tess wrote in a group".
- **A locked phone** shows no names either, unless the person turned on "Show names on the lock
  screen". That holds for calls too.
- The page for a conversation has no preview of its text in the list of recent apps.

### What direct messages need

| From | What |
| --- | --- |
| The server | The conversations of a person, with people, unread messages and the time of the last one |
| | Who may write, the list of blocked people, and one refusal for all reasons |
| | Requests, apart from conversations, without a word to the sender |
| | Ringing, and that it was answered or declined on another device |
| The app | Text, files and voice messages, opened on the device, with one state for each message |
| | The devices of each person, in one of the three states, and whether sending is stopped |
| | Older messages from an own device, with how far it is |
| | Search in what is stored on the device |
| | The locked backup: whether there is one, from when, how large, and whether it needs a new code |

### Still open for direct messages

- Reporting a private message ([#171](https://github.com/Sinoffate/null9/issues/171)). The way is
  decided in #470: the person picks the messages and sees exactly what is sent, and to whom. The
  screens come with that issue.
- Whether a blocked person still sees the status of whoever blocked them. These screens change
  nothing there, because both are in the same channels.

## Friends

For [#511](https://github.com/Sinoffate/null9/issues/511). Friends are the same on every server of an
address. Two people are friends once both agreed.

- **"Friends"** stands above "Direct messages", in every server tab. It has the number of requests that
  wait. Nothing else announces a request: no sound, no window and no notification. In the other
  interfaces, a button on the page with all conversations leads there.
- **The page** has requests first, then friends who are online, with their status and what they play,
  then the others, and last the people this person asked. "Message" is on each row. A row without a
  server in common says so, and never shows that friend as online.
- **Asking** is in the menu of a person, in the profile, and behind "Add a friend", which lists everyone
  who shares a server.
- **Before accepting,** the app says that friends can write to each other without asking first. On the
  page, this stands above the requests. In a menu or a profile, a question with these words opens.
- **"Delete"** says that nobody is told. Whoever asked still sees "You asked", with "Take back". The app
  never says "waiting for an answer", because there may be none coming.
- **Removing** asks first, and says that this person is gone from the other's list too.
- **Blocking** is on each row and ends the friendship.

## Link previews

For [#480](https://github.com/Sinoffate/null9/issues/480). The sender's app fetches
them, and they start turned on, as [decision 0029](../decisions/0029-the-senders-app-fetches-link-previews.md) says.

![A link with a title, a text and a picture, and one without a picture](desktop-link-preview.png)

- **The card** stands below the message, with the site, the title, up to three lines of text and
  a picture of at most 420 by 240. The site comes first, because the rest is what a stranger
  wrote. It is never cut, because the end says where the link leads. It is plain text, with nothing to press but the card.
- **The link** itself stays as it was typed. The card opens it with the same question as the link.
- **At most three** cards for each message. Several links to one page are one card.
- **The author** can remove a card, with the cross on it. The app asks first. The card is then gone
  for everyone and does not come back when the message is edited. Whoever may delete the message can do it too.
- **While it loads** nothing shows, so that a card never pushes away what someone reads. It
  appears when it is complete, and the list keeps its place.
- **If there is none,** the link stays alone, without an error.
- **Turning them off** is in the settings for the look, with a sentence on who learns what. The
  host's switch is in the settings of the server.
- With "Load pictures by themselves" turned off, the picture waits for a press here too. Links that this person sends
  get a card without a picture.
- A screen reader reads "Preview from maps.example: Snow peaks, a map for 24 players", once.
- In direct messages there are none yet. Decision 0029 says how they could.
- On Android the card is as wide as the messages.

| From | What |
| --- | --- |
| The app of whoever sends the link, through the server | Site, title, text and picture of a link, already checked |
| | That a card was removed |
| | Whether the host allows previews |
