# Five more: helping a friend, streams on a phone, and lighter devices

Five features that the project owner picked from a list on 1 January 2027, after the ones in
[the fifth plan](fifth-calls-and-streams.md).
**The owner agreed to this plan on 1 January 2027. Nothing of it is built yet.** The sizes and the
[rules for all of them](calls-and-streams.md#rules-for-all-of-them) are the same as there.

| Joins the group | Feature | Size | Needs first |
| --- | --- | --- | --- |
| **Livelier streams** | [Help a friend: point](#help-a-friend-point) | Medium | A drawing |
| | [Help a friend: click](#help-a-friend-click) | Large | Pointing, and a trial |
| | [Only the sound of a stream](#only-the-sound-of-a-stream) | Small | |
| **Phone and couch** | [Keep watching on your phone](#keep-watching-on-your-phone) | Medium | |
| | [Save battery in long calls](#save-battery-in-long-calls) | Medium | Measuring what a call uses today |
| **Make it yours** | [Gentle on old computers](#gentle-on-old-computers) | Small | |

Two sizes are larger than on the list, where the stream on the phone and the battery were small.

## Help a friend: point

- **What it does:** someone shares their screen and picks one viewer, who can then show things on the picture with a dot and a ring. "Press here" becomes easy to say.
- **Nothing on the computer is touched.** The dot is only drawn. It can't press, move or open anything.
- **The person who shares allows it,** anew in each share, for one person from the list of viewers. One press ends it, and so does the end of the share.
- **The viewer then presses "Start pointing".** Before that, nothing of their mouse is sent.
- **Everyone who watches sees the dot,** with the name of whoever points. It fades three seconds after it stops moving.
- **On Windows the dot also lies on the real screen,** as our overlay for games does, and viewers don't see it twice. Under Wayland an app can't place such a thing, so the person sees it in the preview
  of their own share.
- **The server learns only that someone points.** Where the dot is goes encrypted to those who watch the share.
- **With the pause card on,** nobody can point.
- **Done when:** a dot is at the right place within a fifth of a second, also on a screen with enlarged text and with two screens, and a test shows that only the chosen person's dot appears.
- **Left out:** drawing lines, which is planned apart, two people who point at once, and pointing on a phone's screen.

## Help a friend: click

- **What it does:** the person who shares can let the one who points also move the mouse, click and scroll.
- **It comes second.** With a mouse, somebody can do almost anything on a computer. That is why [passing the controller](more-game-nights.md#pass-the-controller)
  allows a gamepad and nothing else. Those who pretend to be a helper use such tools too.
- **`security-engineer` agreed to it in this shape only:**
  - **Mouse only.** Never keys or text, so nobody else can type a password or a command.
  - **One window,** which the person who shares picks. Null9 checks before each click that it is in front, and that nothing covers it at that place. When it isn't sure, it drops the click.
  - **Never** in Null9 itself, in questions of Windows, or in programs that run as administrator. The small program that clicks has no special rights, so Windows [blocks the last ones](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-sendinput) by
    itself.
  - **Only someone whose code was compared.** For a controller Null9 only advises it. Here it is a must.
  - **Ten minutes,** then the person has to allow it again. It is never remembered.
  - **It ends at once** when the share stops, the window closes, or who is in the call or watches changes, and when the compared code no longer counts.
  - **The person's own mouse always wins,** a sign stays on the screen, and one press or a key stops it at once, also in the middle of a click.
- **The server can't make up a click.** Each one is encrypted and signed between the two devices, with the same library as calls. The small program takes
  nothing from other programs on the computer.
- **Windows first.** Under Wayland, the [desktop asks the person](https://flatpak.github.io/xdg-desktop-portal/docs/doc-org.freedesktop.portal.RemoteDesktop.html) by itself, but we found no way there to keep clicks to one window. So it isn't offered there.
- **Done when:** a trial shows that no click lands outside the window, also while windows move, open and close, that a stop takes less than a tenth of a second, and someone helped somebody
  else with a real task.
- **Left out:** keys and text, sending files this way, helping while the person is away, and Android.

## Only the sound of a stream

- **What it does:** "Only the sound" below a stream closes the picture, and the sound and the voice of who streams go on. One press brings the picture back.
- **The picture is really gone.** The device doesn't receive it any more, which saves data, battery and work. On mobile data, an hour of a stream's sound is about 70 MB.
- **A small line stays** with the name, the volume, "Show the picture" and "Stop".
- **The person still counts as a viewer,** and whoever streams sees them in the list as before. They aren't told that the picture is closed.
- **If the stream has no sound,** the button isn't there.
- **On a phone** the sound goes on with the screen off, with "Stop" in the notification.
- **Done when:** a test shows that no picture arrives while it is closed, the sound has no gap on the way there and back, and the picture is back within two seconds.
- **Left out:** closing the picture by itself, and only the sound of something watched together.

## Keep watching on your phone

- **What it does:** someone watches a stream on their phone and opens another app. The stream goes on in a small picture, which Android calls
  [picture-in-picture](https://developer.android.com/develop/ui/views/picture-in-picture).
- **Only when a stream is large on the screen.** Leaving Null9 from a chat or the call opens nothing.
- **The small picture shows only the stream,** with "Mute" for the call and "Only the sound". No names and no messages are on it, because it lies over other apps.
- **The pause card shows there too,** and when the stream ends, the small picture closes.
- **It receives the [small size](https://github.com/Sinoffate/null9/issues/712)** of the stream, once there is one.
- **When the screen turns off,** the picture stops and the sound goes on.
- **It is on at first,** and can be turned off. Android also has a switch of its own for it.
- **It needs Android 8,** and some phones with little memory don't have it. Then everything stays as it is today.
- **Done when:** on two phones, the small picture is there within half a second after leaving Null9, the call has no gap, and coming back shows the stream where it was.
- **Left out:** two streams at once, cameras, and computers, where a stream has [its own window](../design/main-screens.md) already.

## Save battery in long calls

- **What it does:** on a phone, a call does less while the screen is off, and afterwards the person sees what the battery lost.
- **First we measure** on a real phone: an hour of a call with the screen off, muted and talking, with and without a watched stream. Nobody knows yet where the battery goes.
- **What we expect to stop** while the screen is off: pictures of streams and cameras, everything that only draws, and numbers that nobody looks at, such as the details of the connection.
- **What never changes:** how voices sound, how fast they arrive, the keys, and the check that everything is encrypted.
- **"Battery: 81 to 74 % in 2 hours"** is on the page of the call and stays there until the next one. Android tells an app only how full the phone is, and not what each app used. So it says "the whole phone, with
  other apps and the screen".
- **Only on the device.** Nobody else sees it, and nothing is sent.
- **When Android's own battery saver is on,** Null9 asks once whether to close the pictures of streams too.
- **Done when:** the numbers before and after are in the docs, a muted call with the screen off uses clearly less than today, and the call sounds the same in our measurements. The exact goal follows from the measuring.
- **Left out:** lower quality of voices, and computers.

## Gentle on old computers

- **What it does:** one switch, "Keep it light". Moving pictures, effects of names, moving backdrops, floating reactions and changes of pages all stand still or go away.
- **Everything still works.** A reaction shows without floating, and a picture that moves has its first image, with a button to play it.
- **Most of it is there already:** many parts of Null9 stand still when the system asks for less motion. The switch does the same for Null9 alone, and for the parts that don't listen yet.
- **The own choices stay stored,** and are back when the switch goes off.
- **Null9 offers it when it notices that it draws too slowly,** for ten seconds or more while the person uses it. A line says "Null9 runs slowly here. Keep it light?" with "Yes" and "No". After "No" it never asks again on
  this device. Somebody who leaves it alone sees it again at most once each time Null9 starts. It doesn't ask during a stream or a share of one's own.
- **It measures only how long its own drawing takes.** Nothing is sent or kept.
- **On phones too,** where it goes well with saving battery.
- **Done when:** with the switch on, a window that nobody touches draws nothing new, a test goes through all interfaces for anything that still moves, and the offer comes on a slow computer and never on a fast one.
- **Left out:** lower quality of streams or voices. Streams get a lighter picture with [two sizes](https://github.com/Sinoffate/null9/issues/712).

## In which order

- **At once:** gentle on old computers, only the sound of a stream, and measuring the battery.
- **After only the sound:** keep watching on your phone, because both close a picture and keep its sound.
- **After its drawing:** pointing.
- **Last:** clicking, after pointing and a trial.
- What changes `app/lib/call/` merges one at a time, as before.

**Open issues:** the drawings ([#1097](https://github.com/Sinoffate/null9/issues/1097)), pointing ([#1098](https://github.com/Sinoffate/null9/issues/1098)), clicking ([#1099](https://github.com/Sinoffate/null9/issues/1099)), only the sound
([#1100](https://github.com/Sinoffate/null9/issues/1100)), the small picture on a phone ([#1101](https://github.com/Sinoffate/null9/issues/1101)), the battery ([#1102](https://github.com/Sinoffate/null9/issues/1102)) and the switch for old computers
([#1103](https://github.com/Sinoffate/null9/issues/1103)).

## What needs an answer first

`security-engineer` agreed to pointing and to clicking on 1 January 2027. The conditions are in the texts above. It reviews both when they are built.

From `ux-engineer`: drawings of pointing, the line for only the sound, the small picture, and the offer to keep it light.

Not known yet: **nothing was tried.** The facts about our own code and about Android and Windows come from reading on 1 January 2027.
