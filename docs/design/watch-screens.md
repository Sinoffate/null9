# Screens for watching a share without joining voice

**Status:** Built for release 0.3.0
([#269](https://github.com/Sinoffate/null9/issues/269)). The project owner asked for this, and has not seen the screens yet.

Who may watch, and how the app knows who does, is in the security design for the same
issue. This page says how it looks. The rules from [main screens](main-screens.md) and
[encryption status](verify-screens.md) hold here too.

## Starting to watch

![The list of channels with a Watch button beside someone who shares](desktop-watch-button.png)

![The same on Android](android-watch-button.png)

- "Watch" stands beside everyone who shares, in the list of channels and on the voice
  channel's page. It never joins voice. The channel's own row does that.
- Someone who may not join the channel gets no button.
- For someone in that call, the button does the same, and they stay in the call.
- People outside the call see who is talking in it, in the list of channels, also while they
  watch. They don't hear it.
- A screen reader says "Watch Mako's screen".

## Watching

![Watching a share, with the viewers beside it](desktop-watch-only.png)

![The same on Android, with the viewers below the picture](android-watch-only.png)

| Part | What it does |
| --- | --- |
| Panel at the bottom left, or at the bottom on Android | Says what is watched, the encryption status, and that the person is not in voice. It stays while they read other channels |
| "Join voice" | Joins that channel. The picture goes on |
| "Stop watching" | Closes the picture. The person is off the list within about 4 seconds |
| "4 viewers" above the picture | Shows or hides the list. Whether it is open is remembered |

- **Volume** is an icon beside the other buttons of the picture while the share has sound. It
  opens like [the details](main-screens.md#the-details-of-a-stream), with a button that
  silences the share and a slider up to 200%. It changes only what this person hears.
- It is also in full screen and in a window of its own. The volume is kept for the person who
  shares, so it holds for their next share too.
- **The list** has one row for each device, with "In voice" or "Only watching". "Only
  watching" is also right for someone who is in another call.
- It counts the viewers, the person themselves included, and not the one who shares.
- Behind it stands what the app knows of the device, in the words of the [encryption
  window](verify-screens.md#what-encrypted-means). Warnings come first, in coral.
- The list takes the place of a chat, thread or list of people that is open on that side.
  That comes back when the list is closed.
- In full screen and in a window of its own, the number of viewers stays with the other
  controls. It opens the list together with [the details of the
  stream](main-screens.md#the-details-of-a-stream).
- With several shares, the list belongs to the one that is large.

![Watching a share in one channel while talking in another](desktop-watch-other-call.png)

Someone in another call keeps it. The call panel says what they watch and whom they hear.

## Watching several at once

![Three shared screens at once, each as large as the others](desktop-watch-several.png)

![One of them large, with the others small below it](desktop-watch-one-large.png)

![Two shared screens on Android, one below the other](android-watch-several.png)

The project owner asked for this, and has not seen these screens yet. Up to 15 shares and
streams can be open, from one channel or several. The Null9 server sets that limit. It was four
until the owner asked for 15 on 2027-01-01.

- "Watch" adds one to those that are open. With two or more, all show at once, as large as
  the space allows. They stay in the order in which they were opened, and never move because
  someone talks.
- A click on a picture makes it large. The others stand small below it, or to its right if
  that leaves the large one larger. A click on a small one swaps them, and "Show all" goes
  back.
- A tile is never less than 300 wide. Fifteen fit without scrolling where the tiles have 1240 by
  880, about a full window on a screen of 1920 by 1080. In a smaller one the page scrolls. Tiles that are out of sight don't come in, as
  [watch keys](../watch-keys.md#the-connection) say.
- The viewers, or the chat of a stream, stand only beside the large one. Everywhere else the
  viewers are behind [the icon for the details](main-screens.md#the-details-of-a-stream).
- Each has its own volume above its picture, so that one can be silent while another is heard.
- One that is in a window of its own leaves its room to the others. A line above them says
  where it is, with "Show it here".
- On a phone they stand below each other. A stream with its chat has no room for the small
  ones there, so only "Show all" leads to them. With large text, all of it scrolls.
- The panel says "Encrypted" only when that holds for all of them. "Stop watching" there
  closes all, and the cross above a picture closes that one.
- When the voice of the call suffers, pictures pause one after another, and the large one is
  the last. The rules are in [watch keys](../watch-keys.md#the-connection).

## Only the sound

Built for after 0.5.0 ([#1100](https://github.com/Sinoffate/null9/issues/1100)).

- "Only the sound" stands beside the volume while a share has sound, also in full screen and in a
  window of its own, which then close. Its sign is a picture with a line through it, because
  "Deafen" has the headphones. A small picture beside a large one has no room for it.
- The picture closes, and the sound of the share and the voice of the person who shares go on.
- A line takes the place of the picture, with the name, the volume, "Show the picture" and
  "Stop". The viewers or the chat get the room. With several shares, each that is only heard
  has its own line above the others.
- The person stays on the list of viewers, and nobody is told that the picture is closed.
- Only "Show the picture" opens it again. Until it is there, the page says "Opening the
  picture", and "Only the sound" goes back.
- If the sound ends, the line says "No sound right now" and stays.
- While the person reads something else, the panel says "Listening to Mako's screen", with the
  volume and "Show the picture".
- On a phone the sound goes on with the screen off or in another app. A notification says so
  without a name, and its "Stop" ends it. In a call, the notification of the call says it, and
  "Stop the stream's sound" there leaves the call alone. Closing Null9 ends the sound.

## Waiting, and when it does not work

![Waiting for the picture](desktop-watch-waiting.png)

![The same on Android](android-watch-waiting.png)

![The share is not available](desktop-watch-not-available.png)

![The same on Android](android-watch-not-available.png)

![The share is full](desktop-watch-full.png)

![The same on Android](android-watch-full.png)

![The person who shares took them out](desktop-watch-taken-out.png)

| When | It says | It offers |
| --- | --- | --- |
| No picture yet | "Checking encryption", as in the picture | Cancel |
| Not let in after 10 seconds | "This share is not available", as in the picture | Try again, Join voice, Close |
| No place is free for people outside the call | "This share is full", as in the picture | Try again, Join voice, Close |
| The person who shares took them out | "Mako took you out of this share", as in the picture | Close |
| The share ended | "Mako stopped sharing" | Close. It closes by itself after 10 seconds |
| The person lost access, or a moderator took them out | "You can't watch this any more" | Close |
| The key changes, or the connection is lost for a moment | "Reconnecting", over the last picture, which is made dark | Stop watching |
| The connection is too slow for all pictures, or the voice of the call suffers | "Paused, so that the rest stays clear". It comes back by itself | Stop watching |

- "Not available" gives both possible reasons, because the app can't tell them apart. It
  never says that Mako refused, and Mako is not told that someone tried.
- Someone who leaves the call while the share is full gets "This share is full" in place of
  the picture. The app does not ask before they leave. "Join voice" brings the picture back.
- After being taken out, "Watch" beside Mako becomes the word "Sharing" until a new share
  starts. Someone in the call stays in it, and the message leaves out "You can still join
  voice".
- "Join voice" shows only to those who are not in that call.

## The person who shares

![The share window says who can watch](desktop-watch-before-sharing.png)

- The window says this each time, before sharing starts, with the name of the channel.

- **"Share sound too"** is a switch in the same window. It is off at first, and later as the
  person left it. Below it stands whose sound viewers hear: that of the window's program, or of
  everything but Null9. Someone who may not speak does not get the switch.
- While sound goes along, the call panel says "You share your screen and sound". If it stops
  working, the share goes on without it and a message says so.

![The number of viewers in the call panel, and the list](desktop-watch-viewers.png)

- The number of viewers shows all the time, also with no viewers: "0 viewers". Pressing it
  opens the list.
- Someone who starts to watch makes no sound and no message. Only the number changes, and a
  screen reader does not read it out.

- "Take out" stands on each row, and a screen reader says "Take Dax out of this share". On
  phones it is the same list, with buttons 48 high.

![The question before a viewer is taken out](desktop-watch-take-out.png)

- The question comes first, because it can't be undone during the share. Enter never presses
  "Take out", and Cancel goes back to the list.
- For someone in the call it adds "Dax stays in voice".
- The row says "Taking out" until they are out, and then goes away. The app sends no picture
  to anyone in that time, so the others see "Reconnecting" if it takes longer than a moment.

![A question about a device with a warning](desktop-watch-question.png)

A device that would get one of the four warnings is let in only after this question.

- The text is that of the warning. "Keep out" is the yellow button, and Enter never presses
  "Let them watch".
- It does not take the focus, and no answer means that the device stays out. The question
  goes away when the person stops asking to watch.
- If Null9 is not in front, a desktop notification says "Someone wants to watch your
  screen", without a name, because the notification could be in the picture.
- Several at once are asked about one after another, with "and 2 more".
- "Look closer" opens the explanation of the warning. For a device that is not in the call,
  it leaves out "Compare codes" unless both apps have a code for the two of them.

### Seeing what you share

- **"Show preview"** in the call panel, or in the panel of a stream, shows people what they
  share while it goes on. "Hide preview" ends that. The device remembers the choice.
- It is off at first. It costs the computer a little, and someone who shares the whole screen
  sees the preview in the preview.
- It can stand in a window of its own, for example on a second screen.
- **It shows what is captured, not what viewers get.** So it works before anyone watches, needs
  no connection, and does not show a poor one. It has up to 30 pictures a second and no sound.
- It has as many pixels as the place where it is shown, up to 1920 by 1080, so that it is sharp
  in the panel and in a large window, and costs no more than it has to.
- It takes no pictures in the panel while the app is minimized.
- There is none for a stream from OBS, which shows its own. Nor is there one under Wayland
  without the [share part](../../app/share_part/README.md), because the desktop would ask once
  more what to share.
