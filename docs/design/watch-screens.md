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

- **Volume** stands below the picture while the share has sound: a button that silences it, and
  a slider up to 200%. It changes only what this person hears. On a phone it is at the top of
  the list of viewers.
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
- With several shares, each one is a tab with a list of its own.

![Watching a share in one channel while talking in another](desktop-watch-other-call.png)

Someone in another call keeps it. The call panel says what they watch and whom they hear.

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
| The voice of the call suffers from the picture | "Paused, so that your call stays clear". It comes back by itself | Stop watching |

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
