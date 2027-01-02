# Screens for pointing, listening to a stream and lighter devices

**Status:** Proposals for [#1097](https://github.com/Sinoffate/null9/issues/1097). The line about the battery is
built, the rest is not. The project owner has not answered on the drawings yet. What each part does comes from the plan
[sixth calls and streams](../plans/sixth-calls-and-streams.md), which the project owner agreed to. What the screens added is listed under [beyond the plan](#beyond-the-plan).

The rules from [main screens](main-screens.md) and [everyday calls](everyday-call-screens.md#rules-for-these-screens) hold
here too. Phones are drawn at 360 by 640, which is a small one.

| Part | Built in |
| --- | --- |
| [Pointing on a shared screen](#pointing-on-a-shared-screen) | [#1098](https://github.com/Sinoffate/null9/issues/1098) |
| [Clicking for a friend](#clicking-for-a-friend) | [#1099](https://github.com/Sinoffate/null9/issues/1099) |
| [Only the sound of a stream](#only-the-sound-of-a-stream) | [#1100](https://github.com/Sinoffate/null9/issues/1100) |
| [The small picture on a phone](#the-small-picture-on-a-phone) | [#1101](https://github.com/Sinoffate/null9/issues/1101) |
| [What a call took from the battery](#what-a-call-took-from-the-battery) | [#1102](https://github.com/Sinoffate/null9/issues/1102) |
| [Keep it light](#keep-it-light) | [#1103](https://github.com/Sinoffate/null9/issues/1103) |

## Where to find them

| What | On a computer | On Android |
| --- | --- | --- |
| Letting somebody point | The list "Who watches your screen" | Not there, because nobody can point on a phone's screen |
| Pointing | A line above the picture, once one is allowed | The same |
| Clicking for a friend | Once somebody may point, a line in the call panel of the person who shares. Windows only | Not there |
| Only the sound | A button beside the volume of a stream, later in its "More" | The same |
| The small picture | Not there, a stream has its own window | It opens when the person leaves Null9. Settings, "Streams" |
| The battery | Not there | During a call in the details behind the ping, afterwards at the bottom of the page of the channel |
| Keep it light | Settings, "Look", at the top | The same |

There is one new button on a stream, "Only the sound", and one beside each viewer. There is no new line above the channels and no new settings page.

## Pointing on a shared screen

### The person who shares

![The list of viewers, with "Let them point" beside each](desktop-point-allow.png)

- **"Let them point" stands beside each viewer,** in the list that "3 viewers" opens. One person at a time. The same button beside
  somebody else passes it on.
- **It doesn't ask again,** because a dot can't press, move or open anything. The list says so.
- **"Take out" stands apart,** with room between the two, so that nobody presses the wrong one.
- **With many viewers** the names scroll. The sentence about what pointing can't do stays in view below them.

![The list with many viewers, while Tess may point](desktop-point-list-states.png)

- **The call panel then says "Tess may point"** with "End it" beside it, and "Tess points" while the dot moves. One press ends it at once. So does the
  end of the share. The pause card takes the dot away too, also with its hotkey.

![The dot on the real screen](desktop-point-screen.png)

- **On Windows the dot lies on the real screen,** with the name below it. The mouse goes through it. It isn't in the picture that is sent, so viewers see only one.
- **Under Wayland** it is in the preview of the share, which opens by itself when somebody starts to point. Without a preview the panel says that only the viewers see the dot.

### The person who points

![Ann has allowed it, and nothing is sent yet](desktop-point-offer.png)

![Pointing](desktop-point-viewer.png)

- **Nothing is sent before "Start pointing".** Otherwise everyone would see each move of the mouse of somebody who doesn't know it yet.
- **The mouse over the picture is the dot.** Outside the picture it sends nothing. A click makes the ring larger for a moment.
- **"Stop pointing"** gives it back. The person who shares can allow it again.

![Both sides in all their states](desktop-point-states.png)

- **Everyone who watches sees the dot and the name,** also in full screen and in a window of its own. It fades three seconds after it stopped.
- **The dot has a white ring with a dark edge,** so that it can be seen on any picture. It isn't yellow, because it waits for nobody.
- **The name stands below the dot,** and goes to the other side near an edge. It never covers what the dot is on.
- **Without a mouse:** the arrow keys move the dot while the picture has the focus, with Shift in larger steps, and Enter makes the large ring.
- **A screen reader** says "Tess points on your screen" once to the person who shares, when it starts, and "Pointing ended". It doesn't read where the dot is.
- **With less motion,** the dot goes away at once instead of fading.

![On Android: allowed, pointing with a finger, and somebody else points](android-point.png)

- **On a phone a finger on the picture is the mouse.** The dot is a little above it, so that the finger doesn't cover it. At the lower edge it moves down to the
  finger, so that every place can be reached.

| From | What |
| --- | --- |
| The server | That somebody points, and who. Not where |
| The viewers, encrypted | The place of the dot, as a part of the width and height of the picture |
| The list of viewers | Who can be picked, and whether their Null9 is new enough |

## Clicking for a friend

It comes after pointing. `security-engineer` agreed to it with conditions, which are in [#1099](https://github.com/Sinoffate/null9/issues/1099), and looks at a trial first.

![Choosing the window](desktop-click-allow.png)

- **It is always a second step.** Only the one who may point can get it, with "Let them click too" in the call panel of the person who shares.
- **The person who shares picks one window.** Windows that can't be clicked in, such as Null9 itself and programs with special rights, aren't in the choice. Nothing is chosen at first.
- **The window for it says what can happen,** and that nobody from Null9 ever asks for it. "Let Tess click" isn't yellow, and Enter doesn't press it.
- **Without compared codes** the line leads to comparing them instead. Both have to be at a computer.

![The sign on the real screen](desktop-click-screen.png)

- **The window has a frame, and above it stands a sign** with the name, the minutes, the hotkey and "End it". It lies over everything, can be dragged along the edge of the window, and can't be hidden.
  Viewers don't get it in the picture.
- **Three ways end it at once:** "End it" on the sign, "End it" in the call panel, and Ctrl+Alt+End. The hotkey can be changed. If another program has it, the sign and the window don't name one.

![The one who helps](desktop-click-viewer.png)

- **Everything outside the window is darker.** A click there does nothing.
- **Nothing is sent before "Start clicking",** as with pointing.

![Both sides in all their states](desktop-click-states.png)

- **The own mouse wins.** The clicks of the other wait until it has rested for a second. What was clicked meanwhile is dropped, and never done later.
- **After 10 minutes it has stopped already.** "10 more minutes" starts it again. No answer means no.
- **It ends when somebody joins, leaves or starts or stops watching,** and says why. Pointing goes on, and the person who shares can allow clicking again.
- **A click that did nothing** says "That place can't be clicked", always in the same words. So the one who helps doesn't learn which other window or question is open.

| From | What |
| --- | --- |
| The server | Only that somebody points. Not that they click, nor where |
| The two devices, encrypted and signed | Each click, and whether it was done |
| The windows of this computer | Names and pictures for the choice. They stay on the device, and only the name of the chosen one goes to the other person |

## Only the sound of a stream

![The button beside the volume](desktop-only-sound-button.png)

![The line that stays, in a call](desktop-only-sound.png)

- **Its sign is a picture with a line through it,** so that nobody takes it for "Deafen", which has the headphones.
- **"Only the sound" stands beside the volume,** also in full screen and in a window of its own, which then close. Without sound in the stream, it isn't there.
- **The line takes the place of the picture,** with the name, the volume, "Show the picture" and "Stop". The people of the call or the chat get the room.
- **Once a stream has "More",** the button moves there, beside "A lighter picture". Then the buttons stay within their limit.

![Listening to one stream and watching another](desktop-only-sound-beside.png)

- **With several streams** the line stands above the others. Each stream that is only heard has its own line.

![All states of the line, and the panels](desktop-only-sound-states.png)

- **Nothing opens the picture by itself,** neither a director nor the end of a pause.
- **While the person reads something else,** the panel says "Listening to Mako's stream" with the volume and the way back to the picture.

![On Android: the button, the line, and the locked phone with and without a call](android-only-sound.png)

- **On a locked phone** the notification says that a stream is heard, without a name or a title. In a call, the call's own notification says it, and there is no second one.

| From | What |
| --- | --- |
| The running stream | Whether it has sound, is paused or has ended |
| This device | That the picture is closed. The person who streams isn't told |

## The small picture on a phone

![Over another app, after a press, paused, and the settings](android-small-picture.png)

- **Only the stream is on it.** No name, no title, no message, no reaction and no number of viewers.
- **A press shows the buttons,** which Android draws. It allows only icons there, so they have their words only for a screen reader: "Mute" or "Unmute", and "Only the
  sound". Android adds its own for closing, going back and its settings.
- **"Only the sound"** closes the small picture, and the sound goes on as on a locked phone.
- **The cross stops watching.** The call goes on. Without a call, Null9 is then quiet.
- **"Unmute" never opens a microphone that a moderator closed.** The server refuses it, and the button can't be pressed.
- **Going back to Null9** shows the stream where it was.

![The small picture in all its states](android-small-picture-states.png)

- **When it closes by itself,** it says so for three seconds: the stream ended, or is closed. Why it is closed is said only in Null9.
- **The setting** is on "Streams". If Android's own switch is off, the page says so and leads there. On a phone that can't do it, the setting isn't there.

It needs nothing from the server.

## What a call took from the battery

![During a call in the details, after it, the question, and after "Close them"](android-battery.png)

- **During a call** the numbers so far are in the details that open from the ping, and not on the page of the call.
- **After the call** one line in muted text is at the bottom of the page of that channel. It stays until the next call.
- **It always says "the whole phone, with other apps and the screen".** That part is never cut, and a screen reader reads it with the numbers.
- **It comes after 10 minutes.** Before that the numbers mean little.
- **With little room,** the line is the first thing that goes below the edge of the page. It never pushes the buttons of the call.

![A phone that was charged for a while, and one that lost nothing](android-battery-states.png)

- **If the phone was charging the whole time,** there is no line.
- **If it was charged in between,** one pair of numbers would mislead. Then the line says "Battery: 9 % lost in 1 hour".
- **Who comes back to the same call within a minute,** such as after a lost connection, is still in it.
- **A guest doesn't have it,** because the page of their channel closes with the call.
- **The question** comes when Android's battery saver is on and a stream is open, once on this phone. It stands in the call panel, as the last in the [order of
  questions](everyday-call-screens.md#rules-for-these-screens). Without a call it stands above the picture. The choice is a switch on "Streams", so that it can be changed.
- **After "Close them"** the line for [only the sound](#only-the-sound-of-a-stream) says why the picture is closed. "Show the picture" brings it back for this stream.
  A stream without sound keeps its picture, and so does one that is opened by hand meanwhile.

It needs nothing from the server, and nothing is sent.

## Keep it light

![The offer, above the chat](desktop-light-offer.png)

- **The offer stands at the top of the page,** with the other shared notices. It moves the page down and covers nothing. The call panel stays as it is.
- **It waits for an answer** and doesn't take the focus. Leaving it alone is neither "Yes" nor "No", and it comes again at most once each time Null9 starts.
- **After "No"** it never comes again on this device. The switch stays on "Look". What the offer says after an answer goes by itself after 10 seconds.
- **It doesn't come** while the person streams or shares, where the system already asks for less motion, or while something else waits in the same place.

![The switch on "Look"](desktop-light-setting.png)

- **The switch is the first thing on "Look",** so that it is found on a slow computer without scrolling.
- **The choices that stand still are dimmed,** keep their place, and say why. At first that is only "Moving profile pictures". The backdrop and the name effects follow when they are in the app. They are back when the switch goes off.

![A moving picture, reactions, names, and what the offer says afterwards](desktop-light-states.png)

- **What tells something still shows:** who talks, who is muted, that something is loading. It changes without moving.
- **Reactions** to a stream stand in one line over the lower right of the picture, with how often each came. The picture keeps its size. A count goes 10 seconds after the last of its kind.
- **A moving picture** plays once after a press, and then stands still again. A moving emoji in a text only stands still, and has no button.

![On Android: the offer, the switch, and a moving picture](android-light.png)

It needs nothing from the server, and nothing is sent or kept but the choice.

## In the other interfaces

- **The dot and its name** are drawn on the picture of a share wherever an interface shows one. The line for pointing, the question about the battery and the offer to
  keep it light come through the shared notices.
- **Only the sound** has the same line where an interface shows a stream. The small picture is the same for all.
- **"Keep it light" holds in every interface.** What moves there stands still, such as waves, flames and needles. What shows a value still shows it.

## Beyond the plan

These points came up while drawing. `planner` agreed to all of them, and `security-engineer` found nothing wrong in the drawings of pointing, clicking,
the small picture and the locked phone.

1. **Pointing starts only when the viewer presses "Start pointing",** not when it is allowed.
2. **A click makes the ring larger,** and arrow keys can move the dot.
3. **A viewer on a phone can point too,** on the screen of a computer.
4. **The preview opens by itself under Wayland** when somebody starts to point.
5. **"Only the sound" moves into "More"** once a stream has that.
6. **A director doesn't open a picture** that somebody closed.
7. **The cross of the small picture stops watching,** and the call goes on.
8. **The battery's numbers come after 10 minutes,** and during a call they are behind the ping.
9. **The answer about the battery saver is a switch on "Streams",** and the question comes only while a stream is open.
10. **Leaving the offer to keep it light alone** is no answer, and it may come again, at most once each time Null9 starts.
11. **Clicking is offered only after pointing,** and both stop buttons for it leave pointing on.
12. **Ctrl+Alt+End ends the clicking,** and the sign on the screen names it.
13. **A click that did nothing tells the one who helps so,** without the reason.
