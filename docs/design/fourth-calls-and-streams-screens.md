# Screens for night voice, a director and a part of the screen

**Status:** Proposals for [#932](https://github.com/Sinoffate/null9/issues/932). Only [night voice](#night-voice)
is built, for Windows and Linux. The project
owner has not seen the drawings yet. What each part does comes from the plan
[fourth calls and streams](../plans/fourth-calls-and-streams.md), which the project owner agreed to. What the screens
added is listed under [beyond the plan](#beyond-the-plan).

The rules from [main screens](main-screens.md) and [everyday calls](everyday-call-screens.md#rules-for-these-screens) hold
here too. The phones are drawn at 360 by 640, which is a small one.

| Part | Built in |
| --- | --- |
| [Night voice](#night-voice) | [#933](https://github.com/Sinoffate/null9/issues/933) |
| [What is behind you](#what-is-behind-you) | After the trial in [#934](https://github.com/Sinoffate/null9/issues/934) |
| [A part of your screen](#a-part-of-your-screen) | [#935](https://github.com/Sinoffate/null9/issues/935) |
| [Director](#director) | [#936](https://github.com/Sinoffate/null9/issues/936) |
| [Where Null9 starts](#where-null9-starts) | [#937](https://github.com/Sinoffate/null9/issues/937) |
| [Programs on this computer](#programs-on-this-computer) | [#938](https://github.com/Sinoffate/null9/issues/938) |

## Where to find them

| What | On a computer | On Android |
| --- | --- | --- |
| Night voice | "Microphone" on the page of the call | "More", "Microphone" |
| What is behind you | The window "Your camera", before the camera turns on and later with "Change camera" | The same |
| A part of your screen | The windows for sharing and for streaming, once a whole screen is chosen | Not there |
| Direct the streams | "Activities", under "Together" | "More", "Activities" |
| Follow the director | The row of signs in the call, and above the picture | The same |
| Where Null9 starts | Settings, "Start and window", which is today's "Window" | Settings, "Start" |
| Programs on this computer | Settings, "Control pad", with a link from "Hotkeys" | Not there |

There is no new button in the main window. "Together" in "Activities" is full with this.

## Night voice

![Night voice behind the button Microphone](desktop-night-voice.png)

- **It is a switch beside the choice of microphone,** because it is about how one's own voice is sent.
- **The call panel says "Night voice is on"** as long as it is, with "Turn off". So nobody forgets it when they talk normally again.
- **It opens nothing.** Someone who is muted stays muted, and a talk key still has to be held.
- **Leaving the call ends it.** A lost connection and a move to another channel don't.
- **Others see no sign,** and nobody is told.

![A loud room, in the panel, muted, a failure, noise removal, and with a voice effect](desktop-night-voice-states.png)

- **"Your room is not quiet"** shows beside the switch while it is so. It is a hint and no warning, and doesn't come up in the call panel.
- **Noise removal** says "Gentle while night voice is on". The person's own choice comes back afterwards. Someone who turned
  noise removal off keeps it off.
- **If it fails,** the others hear the person as before, and the panel says so.

![Night voice on Android](android-night-voice.png)

| From | What |
| --- | --- |
| The voice path | Whether night voice runs, started or failed |
| | Whether the room is loud enough to be heard |

It needs nothing from the server.

**As built:** the switch stands in the menu that "Microphone" opens, below the microphones. The settings call
the gentle noise removal "Remove some", so they say "Removes only some while night voice is on". Android
has no place for it in the path of the microphone yet, so it does not show the switch.

## What is behind you

![A blurred room, before the camera turns on](desktop-behind-blur.png)

It is built only if its trial works. The [rules for cameras](social-screens.md#turning-it-on) stay as they are.

- **The choice is called "Behind you",** because "background" already means the picture behind the messages and
  behind a channel.
- **The preview is the picture that others get,** only mirrored. It passes through the same step, so a hand that comes out wrong shows here too.
- **Each choice says what it can't do,** always and not behind a link. What someone holds and people behind them can still show, with the plain color
  too. Neither choice claims to hide anything.
- **"As it is" is chosen** until the person picks something else. The last choice is remembered on this device, the color too.
- **Each color has a name,** in its tooltip and for screen readers.

![As it is, one color, starting, too slow, falling behind, stopped, and what others see](desktop-behind-states.png)

- **"Turn on camera" waits** until the effect runs. The window says "Nobody sees you yet".
- **If it falls behind during the call,** nothing is sent. The panel says "Nobody sees you right now" in the place of "Others see you", and a screen
  reader says it too. The picture comes back once the effect keeps up. Null9 tries
  that after about 10 seconds, and waits longer each time, so that the picture doesn't come and go next to a heavy game.
- **If it fails, or was too slow three times,** the panel says "The blur has stopped", with "Try again". It doesn't try by itself any more.
- **For the others** it looks as if the camera was off, without a reason. Theirs never keep the last picture. If the camera is on Android,
  they get a dark gray picture instead, because nothing else can be sent there.
- **Null9 never goes back to the clear picture by itself.** "Change it" opens the window with the preview, and only a press there shows the room.
- **Changing it during the call** is in the same window. The old picture goes on until the person presses "Use it".

![The blur, one color, and falling behind on Android](android-behind.png)

| From | What |
| --- | --- |
| The camera's path | The picture after the effect, for the preview |
| | Whether the effect runs, starts, is late or has failed |

## A part of your screen

![The window for sharing, with a part of the screen](desktop-part-share.png)

- **"Viewers see" is there only for a whole screen.** "All of it" is chosen each time the window opens. So nobody believes that an old frame still holds.
- **"A part of it"** leads to the page with the frame, and "Use this part" comes back here. The little picture then shows the frame.

### Drawing the frame

![Pulling a corner with the mouse](desktop-part-mouse.png)

- **The picture of the screen** is taken when this page opens, and is renewed once a second. It stays on the device.
- **With the mouse:** pull inside the frame to move it, pull an edge or a corner to change its size, and pull outside to draw a new one. With touch it is the same.
- **It starts in the middle** with the shape of an ordinary screen, 16 to 9. On a screen of that shape, it starts as large as half of the area.
- **The size is always in view,** in dots of the screen.

![Moving the frame with the keyboard](desktop-part-keyboard.png)

- **With the keyboard,** the frame is one stop, before the ready-made ones. The arrow keys move it, with Ctrl they change its size, and with Shift the steps are larger. The line that explains
  this shows while the frame has the focus.
- **A screen reader** reads "The part that viewers see", then the size and the place, such as "1920 by 1080, 200 from the left, 190 from the top". After each step it reads only what changed.
- **Escape** goes back without a change.
- **"What opens inside the frame is seen too"** always stands here.

### While sharing

![The line around the part, on the screen itself](desktop-part-line.png)

- **The line stands outside the part,** takes no clicks and no focus, and must not be in the picture.

![Sharing, moving the frame, a changed screen, what viewers see, Wayland, and a computer that can't](desktop-part-states.png)

- **"Move the frame"** opens the same page. Viewers see the pause card from that press on, because the page would otherwise stand in the picture. "Cancel" there keeps the old frame.
- **If the screen changes,** the question stays until the person has looked. Nothing goes on by itself.
- **Under Wayland,** the system asks for the screen first, and the page with the frame comes after that.
- **On a computer that can only share all of it,** "A part of it" is dimmed, with the reason.
- **Viewers aren't told** that it is a part.

| From | What |
| --- | --- |
| The share part | A picture of the screen for the page with the frame, and its size |
| | Whether it can cut, whether the new frame counts, and that the screen has changed |

It needs nothing from the server.

**As built:** the window for sharing has no little pictures of the screens, so the one with the frame stands below "Viewers
see". The page with the frame is a window of its own above Null9, so the call panel needs no "Back to the window". Mute, deafen and leave still work beside it. Under Wayland,
"A part of it" only says that the page comes after the question of the desktop. A screen that is unplugged ends the share, as it
always did.

## Director

![Direct the streams, in Activities](desktop-director-start.png)

![Someone directs, and this person doesn't follow yet](desktop-director-offer.png)

- **The sign "Mako directs the streams"** is in the row of signs for everyone in the call. Nothing opens, and no sound plays.
- **Someone who only watches,** without being in the call, has the same sign on the Streams page, above the picture.

### Following

![Following](desktop-director-follow.png)

- **The bar above the picture** always says who directs, in the same place. It takes the place of the sign.
- **The large picture changes** without a sound. A screen reader says "Now Dax's stream".

![Looking at something else](desktop-director-away.png)

- **A press on any other picture** makes that one large, as [today](watch-screens.md#watching-several-at-once). The director's choice then changes nothing here.
- **The bar says what the director shows now,** so that people know what they miss. "Back to the director" is one press.
- **"Stop following"** leaves the pictures as they are.
- **In a window of its own or in full screen,** the large picture changes there too. The bar lies over the picture with the name, and goes away with it.
- **Only the sound of the large stream is heard** while someone follows. What they set themselves comes back afterwards.

### Directing

![Directing four streams](desktop-director.png)

- **Two steps:** "Make it next" marks a stream, and "Switch to Dax's stream" makes it large. So no stray press changes the picture for everyone.
- **"Large now" and "Next" are words,** not only a border.
- **If nothing is marked,** the large button is dimmed and says "Choose the next one".
- **The director isn't told who follows, or how many.** The server isn't told either. Whoever streams sees their own viewers, as today.
- **"Stop directing"** works at once, without a question.

![Opening, a slow connection, not allowed, four open, ended, nobody directs, the sign, taken over, and dimmed](desktop-director-states.png)

- **If someone watches four streams of their own choice,** Null9 closes none of them. It asks them to close one.
- **Streams that Null9 opened for following** close again when they are no longer large or next.
- **A device that the streaming person has to let in first** waits as usual. The bar says "Waiting for Dax to let you in".
- **Taking over** needs no question. The one before reads who directs now.

![Following and directing on Android](android-director.png)

| From | What |
| --- | --- |
| The server | Who directs and since when, which stream is large and which is next |
| | Whether this person may direct, or take over |
| The video path | Whether the next stream is ready, and whether the connection has room for it |

## Where Null9 starts

![Choosing where Null9 starts](desktop-start.png)

- **"Your first server"** is chosen at first. It is what happens today.
- **"People see you in the channel as soon as Null9 starts"** stands below the choice as soon as it is chosen, and stays there.
- **Only channels that stay** can be chosen. Temporary ones aren't listed, and neither are those where the person has to knock.

![In the channel after the start](desktop-start-joined.png)

- **"Joined when Null9 started"** stands in the call panel for a minute, so that a person who forgot their choice knows why they are here.
- **The usual sounds** for joining play, here and for the others.

![A channel that is gone, full or closed, a call elsewhere, no answer, and offline](desktop-start-states.png)

| When | What Null9 says |
| --- | --- |
| The channel, or the whole server, is gone from this device | Workshop is gone. Choose another channel to start in. |
| It is full | Workshop is full. You can join once someone leaves. |
| The person may not join it any more | You may not join Workshop any more. Choose another channel to start in. |
| A moderator took them out, or they have a timeout | You can't join Workshop now. |
| They are in a call on another device | You are in a call on another device. So Null9 only opened Workshop here. |
| The server doesn't answer | nullHybrid doesn't answer. You are not in Workshop. Join it when the server is back. |
| The device has no connection | This device is offline. You are not in Workshop. Join it when you are online again. |

- **Each stands above the channels, once,** until it is closed. It is no window, and takes no focus. Those with "Choose" can be closed too.
- **Null9 doesn't try again later.** The person may have left the room by then, and would be seen in a call that they don't know of.
- **If someone may not know that a hidden channel still exists,** the server already treats it as gone, and Null9 says that.
- **After an update,** Null9 joins nothing. It can restart only while the person is in no call, so there is none to go back to.

![Where Null9 starts on Android](android-start.png)

It needs nothing new from the server.

## Programs on this computer

![The programs that may control Null9](desktop-programs.png)

- **It is on the page "Control pad",** because a phone and a button box do the same thing: they press a few buttons of Null9 from elsewhere.
- **"This does not protect you from a bad program"** always stands above the list, also while it is empty. It can't be closed.
- **Everything starts off.** Before the switch is on, nothing listens and the list isn't there.
- **Each program has its own switches.** The last three start off and say what others get from them. The first four start on, except for playing sounds,
  because the others hear those.
- **Below the name** stands what it did last, with the time. Only this device knows that, and only the last thing is kept.

![Off, adding one, its key, the commands, the answers, refused, too many, taken out, and in the call](desktop-programs-states.png)

- **A program is added by hand,** with a name and a key. A program without a key gets "refused", and no question comes up in Null9. Otherwise any program could make
  such questions appear.
- **The words are "its key",** and never "password" or "safe".
- **The command answers "done" or "refused",** and nothing else. The reason stands only in Null9. An unknown name, a hidden channel and a full one look the same to
  the program.
- **"Undeafen"** follows the rule of the [control pad](big-screen-and-control-pad.md#rules-for-the-control-pad): without the switch for unmuting, the person hears the others again and stays muted.
- **After a program did something,** the usual sound plays, and the call panel names it: "Button box muted you". In streamer mode it says "A program muted you".
- **Too many commands** stop that program until the person lets it go on. The call panel stays quiet about it.
- **Taking one out** works at once, and so does the switch at the top.

| From | What |
| --- | --- |
| This computer | The programs, their keys, their switches, and what each did last |
| | Which key a command came with |

It needs nothing from the server.

## In the other interfaces

"Direct the streams" comes with the list "Activities", and the sign with the row of signs. The bar for following belongs to the large picture, wherever an interface shows
it. Night voice, the frame, the camera window and the settings open in the normal view. What went wrong at the start comes through the shared notices.

## Beyond the plan

These points came up while drawing. `planner` and `security-engineer` agreed to all of them.

1. **Night voice survives a move to another channel,** and ends only when the person leaves voice.
2. **Someone who turned noise removal off keeps it off** with night voice.
3. **The frame is not remembered.** Each share starts with the whole screen.
4. **Viewers aren't told that they see only a part.**
5. **The pause card covers the whole time of moving the frame,** not only the change.
6. **Directing takes two steps,** and the director never learns how many people follow.
7. **Only the sound of the large stream is heard while following.**
8. **Null9 doesn't try to join later** if it couldn't at the start.
9. **After an update nothing is joined.** Null9 restarts for an update only outside a call.
10. **A program has to be added by hand,** and playing sounds starts off for it.

For whoever builds it: a key never goes to the command as an argument, because other users of a Linux computer can read those. `security-engineer` prefers the
standard input or a file that only its owner can read. A variable of the environment is possible too. The pull request says which one it is.
