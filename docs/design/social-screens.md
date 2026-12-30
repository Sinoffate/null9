# Screens for messages and cameras between friends

**Status:** Proposals for release 0.5.0
([#472](https://github.com/Sinoffate/null9/issues/472)). The project owner has not seen them
yet. The parts come one after the other: cameras are here, and status, pinned messages and
polls, custom emoji, voice messages, sharing from Android, direct messages and link previews
follow.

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
  in the window above, while the old one goes on.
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
| The voice of the call suffers | "Paused, so that your call stays clear". It comes back by itself | |
| The connection of either side is lost for a moment | The person's picture, no old frame of the camera | "Reconnecting", if it is this device's |
| Hidden by this person | "You hid this camera", with "Show" | |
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
