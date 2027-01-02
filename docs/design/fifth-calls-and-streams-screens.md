# Screens for one hand, a phone call and the end of a stream

**Status:** Proposals for [#951](https://github.com/Sinoffate/null9/issues/951). Nothing here is built, and the project
owner has not seen the drawings yet. What each part does comes from the plan
[fifth calls and streams](../plans/fifth-calls-and-streams.md), which the project owner agreed to. What the screens
added is listed under [beyond the plan](#beyond-the-plan).

The rules from [main screens](main-screens.md) and [everyday calls](everyday-call-screens.md#rules-for-these-screens) hold
here too. Phones are drawn at 360 by 640, which is a small one. The large phone is 412 by 915.

| Part | Built in |
| --- | --- |
| [A call with one hand](#a-call-with-one-hand) | [#955](https://github.com/Sinoffate/null9/issues/955) |
| [After a phone call](#after-a-phone-call) | [#952](https://github.com/Sinoffate/null9/issues/952) |
| [Changing networks](#changing-networks) | [#953](https://github.com/Sinoffate/null9/issues/953) |
| [How your stream went](#how-your-stream-went) | [#954](https://github.com/Sinoffate/null9/issues/954) |

## Where to find them

| What | On a computer | On Android |
| --- | --- | --- |
| Buttons for one thumb | Not there | Settings, "Look", under "Arrange the app" |
| Making way for a phone call | Not there | Settings, "Voice and sound", and a line in the call panel |
| Changing networks | In the place of the ping, in the call panel | In the place of the ping, on the page of the call |
| How your stream went | A line where the running stream was, and later "Ended" on the Streams page | The same |

There is no new button in the main window, no new line above the channels and no new settings page.

## A call with one hand

![A call for the right thumb, "More" from the same side, and writing during the call](android-one-hand-right.png)

![The same for the left thumb](android-one-hand-left.png)

- **From the thumb outwards:** mute in the corner, then deafen, "More", a gap, and leave. Left and right mirror each other.
- **Every button is 64 wide and 56 high,** and 48 high above the keyboard. The gap before "Leave" is as wide as a button, and nothing in it can be pressed.
- **The buttons never change their place.** With the keyboard open they move up with the edge of the page, and keep their order and distance from the
  side. They then show only their icons, as today. The lock for "Encrypted" stands in the gap.
- **"More" opens from the bottom on the same side,** and ends above the buttons. "More" has a ring while it is open, and closes it again.
  Everything else that opens from these buttons or from the list comes from that side too.
- **The name of the channel, "Encrypted" and "Others hear you"** are one line above the buttons. If it gets too long, the name is cut first.
- **Camera, Share, Raise hand and Back soon** stay above the call panel, on the page of the call. Only "More" moves from there to the thumb.
- **Every page opened from the call** has the same buttons in the same place.

![Holding a button to talk: right, with the chat open, and left](android-one-hand-talk.png)

- **"Hold to talk"** stands above the first three buttons and never above "Leave". "Mute" stays in the corner.
- **"Open my microphone when I speak"** stays in the list on the page of the call, as today. Beside "Hold to talk", a thumb could open the microphone by accident.
- **With the chat open** it is 48 high, so that someone can talk while reading.

![A large phone: left, right, and with the keyboard](android-one-hand-large-phone.png)

- **On a large phone** the buttons keep their size and their distance from the corner. They don't spread over the width, because then the thumb
  would have to reach farther. The room that is left is on the other side.

![Large text: left, right, and with the keyboard](android-one-hand-large-text.png)

- **With large text** the words don't fit four in a row, so there are two rows. Mute stays in the corner, and leave is at the opposite one, the farthest from it. The
  words stay above the keyboard too.
- **"Hold to talk"** then takes a row of its own above these two. If the panel needs more than half of the page, its text scrolls and the buttons stay.
- **A screen reader** reads mute, deafen, "More" and leave in this order on both sides.

![The setting, at first and chosen during a call](android-one-hand-setting.png)

- **"As usual", "Left thumb" and "Right thumb".** It starts with "As usual", and holds for this phone only.
- **During a call** the buttons below change at once, so that the person can try it there.
- **Held sideways, on a tablet and in the other interfaces** it has no effect. The page says so when one of these is in use.

It needs nothing from the server.

## After a phone call

![While the phone is in use, afterwards, on the locked phone, and the settings](android-phone-call.png)

- **"You are muted since your phone rang"** stands in the call panel with "Unmute" beside it. It stays until the person unmutes, with
  this or the usual button, or leaves the call.
- **While the phone rings or is in use,** the panel says that the person hears nothing and nobody hears them. Mute and deafen rest until then, and leave works.
- **On a locked phone** the notification of the call says the same, without a name. It has only "Open", so that nobody opens the microphone without
  unlocking the phone.
- **The settings** are two switches under "When your phone rings". The second starts off, and isn't there while the first is off. It is the one exception to the
  rule that the microphone never opens by itself. It opens only a microphone that the phone call closed, and never one that the person or a moderator closed. If Null9 isn't
  sure, the person stays muted.

![Muted before, muted by a moderator, unmuted by itself, the camera, a shared screen, and the start of a share](android-phone-call-states.png)

- **One at a time:** first the microphone, then the shared screen, then the camera. In the [order of questions](everyday-call-screens.md#rules-for-these-screens)
  the three come last, with the one about the microphone.
- **If "Unmute me afterwards" is on,** the sign for an open microphone plays before it opens, and the panel says "Others hear you again", with "Mute" beside it.
- **A person who was deafened before** the phone rang stays deafened.
- **Others see** the usual signs for muted and deafened, and nothing about a phone.
- **Viewers of a shared screen see "Paused"** and no picture, because a phone captures its screen in the app itself. The
  panel says so. The [pause card](../plans/calls-and-streams.md#pause-card) works the same way there.

| From | What |
| --- | --- |
| The phone | Whether it rings, is in use or is free. Never who calls |
| The call | Whether the microphone, the camera and a shared screen were on before |

It needs nothing from the server.

## Changing networks

![Changing networks, the server is only reachable at home, and back at home](android-networks.png)

- **"Changing networks" takes the place of the ping** for as long as it lasts. It is a sign and no question, makes no sound, and covers nothing.
- **It shows after half a second.** A move that is faster than that shows nothing.
- **The buttons work meanwhile.** Who is muted stays muted.
- **The call keeps its keys.** If they changed meanwhile, the device sends no sound and no picture until it has the new ones.

![The ping, changing networks, no answer, and only reachable at home, in the call panel](desktop-networks-states.png)

- **If the new network doesn't answer,** it is an ordinary cut with "Reconnecting", as today.
- **"This server is only reachable at home"** comes only if the address of the server belongs to a home network and the device has left that network. In every other case the app says
  that the connection was lost. The sentence doesn't show the address.
- **Back at home** the same place offers "Join again". Null9 doesn't join by itself, because that can be hours later.

It needs nothing from the server.

## How your stream went

![The line after a stream, and the stream on the Streams page](desktop-stream-went-line.png)

- **"Your stream ended. See how it went."** stands where the running stream was. It makes no sound and opens nothing by itself. It goes with its
  cross, once the page was opened, or when the next stream starts.
- **Later,** the stream has "See how it went" under "Ended" on the Streams page. Only the person who streamed has that button, and only on the device they streamed from.

![The page after a stream](desktop-stream-went.png)

- **Three numbers,** then one sentence on the picture, then what went wrong and from when, and what helps.
- **"What this page leaves out"** is always there. It says that viewers aren't listed, and that Null9 can't know how the picture looked for each viewer.
- **The streams before that** are below, ten in all. Each can be deleted, and "Delete all" takes all ten.
- **Someone who comes back** is counted once in "in all". For that the app keeps who watched only while the stream runs, and only the numbers afterwards.

![Smooth, a slow computer, several times, a graphics card on Windows, Wayland, OBS, nobody, deleted, and during a call](desktop-stream-went-states.png)

- **At most three moments are named,** the longest ones, in the order in which they happened. The rest are one sentence.
- **Without numbers** about the picture, the page says why there are none: Wayland, OBS, or a graphics card that encodes it on Windows. It doesn't guess.
- **Deleting** works at once, with "Undo" for 10 seconds.
- **In streamer mode** the line stays away until streamer mode is off.

![On Android: the line, the page, and further down](android-stream-went.png)

| From | What |
| --- | --- |
| The running stream | When it started and ended, how many watch, whether the connection or the computer was too slow |
| This device | The last ten, without names |

It needs nothing from the server.

## In the other interfaces

They have their own places for the call buttons, so the choice for one thumb does nothing there. The sentence after a phone call and "This server is only reachable at home"
come through the shared notices. "Changing networks" stands where an interface shows the ping. The page after a stream opens in the normal view.

## Beyond the plan

These points came up while drawing. `planner` and `security-engineer` agreed to all of them.

1. **The setting is on the page "Look",** under "Arrange the app". The plan calls that page "Appearance".
2. **Camera, Share, Raise hand and Back soon stay where they are,** because the plan names only mute, deafen, the talk button, "More" and leave.
3. **"Hold to talk" works on the pages opened from the call,** also above the keyboard.
4. **With large text there are two rows.**
5. **The locked phone has no "Unmute".**
6. **While the phone is in use, mute and deafen can't be pressed.**
7. **Null9 doesn't join again by itself** once the person is back at home.
8. **"Changing networks" waits half a second** before it shows.
9. **The page names at most three moments,** and deleting has "Undo".
10. **The line after a stream waits for the end of streamer mode.**
