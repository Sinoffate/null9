# Seven more for calls and streams

Seven features that the project owner picked from a list on 30 December 2026, after the ones in
[better calls and streams](calls-and-streams.md) and [more for calls and streams](more-calls-and-streams.md).
**The owner agreed to this plan on 31 December 2026. The [stream calendar](#stream-calendar) is built, the rest is not yet.** The sizes and the rules for all of
them are the same as there.

| Joins the group | Feature | Size | Needs first |
| --- | --- | --- | --- |
| **Everyday calls** | [Find out why it sounds bad](#find-out-why-it-sounds-bad) | Medium | |
| | [Tune each voice](#tune-each-voice) | Small | [Placing people around you](https://github.com/Sinoffate/null9/pull/805) |
| | [Buttons on your headset](#buttons-on-your-headset) | Medium | A trial with real headsets |
| **Livelier streams** | [Apps that cover your screen](#apps-that-cover-your-screen) | Large | The [pause card](calls-and-streams.md#pause-card) |
| | [Share two things at once](#share-two-things-at-once) | Large | Apps that cover your screen, a trial |
| | [Stream calendar](#stream-calendar) | Small | The [app part of events](https://github.com/Sinoffate/null9/pull/803) |
| **Phone and couch** | [Car mode](#car-mode) | Medium | Buttons on your headset |

Two sizes are larger than on the list: "Buttons on your headset" was small, and "Share two things at once" was medium.
On the list, "Apps that cover your screen" was called "Never show these apps". That name promised too much.

## Find out why it sounds bad

- **What it does:** one button checks the microphone, the speakers and the way to the server. Then it says in one
  sentence what is wrong and what to do, such as "Your Wi-Fi loses 6 of 100 packets. Try a cable."
- **You hear yourself back from the server.** You say a sentence and hear it a moment later, as the others would. The
  test in the settings stays on the device, so it can't find trouble on the way.
- **The server still can't listen.** The test runs in a room of its own, with a key that the device makes and never sends.
  Only this device may join it, once to send and once to listen. If anyone else is in it, the device stops sending at once. The server ends
  the room after 60 seconds, whatever the app does, and nothing is kept.
- **During a call** the test doesn't put anyone else's sound at risk: the server mutes the person for the others while it runs, and
  the app says so. Afterwards the microphone is as before, but nobody whom they or a moderator muted meanwhile is unmuted. If the test
  breaks off, the person stays muted.
- **It uses what exists:** ping, loss and jitter of the call details, the
  [upload test](../server-api.md#testing-the-upload), and the [microphone alerts](https://github.com/Sinoffate/null9/issues/630).
- **It only says what it measured.** If all is well here, it says that the trouble may be at the other person's end.
- **The result stays on the device.** The person can copy it as text to send to someone, without names or addresses in it.
- **Done when:** each of these gets the right sentence: a muted microphone, a very quiet one, 5 % packet loss, a slow upload,
  and a server that can't be reached.
- **Left out:** changing settings by itself, and checking someone else's device.

## Tune each voice

- **What it does:** three sliders for a person, for low, middle and high tones, next to their volume. "Less hiss" and "Clearer" are
  ready to pick.
- **Only for you.** It happens on your device, after decrypting. Nobody is told, and the server learns nothing. The app remembers it
  for that person.
- **Where it goes:** at the place in the sound where [people are placed around you](../positional-voice.md), so one step
  does both, and it follows the rules found there. That place exists for Windows and Linux.
- **Never louder than the volume allows.** The step holds back peaks, so that more bass doesn't crackle.
- **Recordings keep the voice as it was sent.**
- **Done when:** a test tone changes by what the slider says, ten tuned voices cost less than 1 % of one processor core,
  and a person whose sliders are in the middle isn't touched at all.
- **Left out:** more than three sliders, and Android until placing people works there.

## Buttons on your headset

- **What it does:** the call button on headphones mutes and unmutes, or leaves the call. The person picks which. On Android it also works
  with the screen off.
- **Android** has a [library for calls](https://developer.android.com/develop/connectivity/telecom/voip-app/telecom) that passes on what
  headsets, watches and cars ask for. It tells the app to hang up. A press that means "mute" isn't promised for every headset,
  so the trial has to show what real ones send.
- **Windows** has [call control](https://learn.microsoft.com/en-us/uwp/api/windows.applicationmodel.calls.voipcallcoordinator) that
  reports muting. Its page asks for permissions that only packaged apps have, so we have to try whether Null9 can use it. If not, Null9
  can still take the play button of the headphones.
- **The button does nothing in Null9** until the person chooses what it does.
- **Taking the play button is a switch of its own,** also off at first, because the same button pauses music.
- **Unmuting needs a sound.** A button in a pocket can open the microphone, so the app always plays its sign for open and for muted.
  Someone who was muted by a moderator stays muted.
- **A phone call comes first.** While the phone rings, the button answers it and Null9 does nothing.
- **Done when:** on at least three kinds of headphones, a press mutes within half a second with the screen off, and the list of those that
  were tried is in the docs.
- **Left out:** Linux, until someone asks for it, and double presses.

## Car mode

- **What it does:** on Android, a screen with two huge buttons, "Mute" and "Leave". Messages of the channel are read aloud, and so is
  who comes and goes.
- **For listening in.** It starts muted. Pressing the large button opens the microphone, and pressing again closes it.
- **Nothing to read and nothing to type.** No chat, no pictures and no streams are on this screen. A watched stream, one's own camera
  and one's own share end when it opens, and the page says so before.
- **Reading aloud** uses the voice on the phone, as [reading messages aloud](https://github.com/Sinoffate/null9/pull/767) does.
  Nothing is sent to a speech service. Private messages are read only if the person turns that on, because others in the car hear them,
  and never while the microphone is open.
- **It starts by hand,** or by itself when a chosen Bluetooth device connects. The second one is off at first. It mutes and reads aloud,
  but Android doesn't let it open the page while another app is in front.
- **We don't call it safe.** It says once that traffic comes first and that the rules of the country hold.
- **Done when:** a call can be joined, muted and left without looking for a small button, and it goes on through a tunnel of a minute.
- **Left out:** Android Auto, whose own rules for apps we would have to meet first, and answering by voice.

## Apps that cover your screen

- **What it does:** you choose apps, such as a password manager or mail. While you share a whole screen and a window of one of them is visible on it,
  viewers see the pause card instead of the whole picture.
- **Windows has no switch for this.** A program can hide [only its own windows](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-setwindowdisplayaffinity)
  from a capture. So the [share part](../../app/share_part/README.md) has to look for the windows of the chosen apps before a picture is encoded.
- **The [trial](https://github.com/Sinoffate/null9/pull/883) says that it works.** A made-up app came and went 10,002 times, and none of the pictures that would
  have been sent showed it. What it took:
  - **Each picture waits** until a check after it finds no such window. That takes less than a thousandth of a second most times.
  - **After the last sign of the app, pictures rest for one second,** because Windows fades windows out. Then the share asks for a new picture, and never sends an old one.
  - **What Windows tells about windows counts too,** because some show for less than 20 ms.
  - **Windows' own views** count as visible: switching windows, the small previews on the taskbar, and changing desktops.
  - **When in doubt, or if the check fails or stops, the picture stops.** It never goes on unchecked.
- **The whole picture is covered, never only the window.** In the trial, a part of the app was outside of the place that Windows gave in 9 % of the pictures.
- **The app never says "never".** Next to the list, always open, it says what it can't hide:
  - a page in a browser tab, a notification, the sound of a chosen app, and what someone copies into another window
  - a chosen app that another program shows, such as a recorder, a magnifier or another taskbar
  - the app's icon and name on the taskbar
- **You see it too.** A sign on your screen says that viewers see the card, and because of which app. The card itself doesn't say why.
- **Sharing a chosen app's own window** asks first, and says that it is on the list.
- **The list stays on this device.** It would tell others which password manager someone uses, so it isn't synced, sent or logged.
- **Only where the share part captures a whole screen on Windows.** Under Wayland, no app may know where the windows of others are. There, and for
  OBS, the app recommends sharing a single window.
- **Done when:** the [leak test](https://github.com/Sinoffate/null9/pull/671) passes with a chosen app that comes and goes, and it was tried on real computers with
  a graphics card, with two screens, and with Windows 10 and 11. The trial had none of these.
- **Left out:** finding passwords in the picture, and choosing websites.

## Share two things at once

- **What it does:** a second screen or window beside the first. Viewers get two pictures and arrange them as they do with
  several streams.
- **What makes it large:** today [one device has at most one share](../watch-keys.md), and one share part has one key at a time. A second picture
  needs a second share part with a key of its own, because two pictures must never use one key. Each has its own
  viewers, so taking someone out of one changes nothing in the other. The server, the apps and the rules
  for viewers all count on one.
- **It costs twice as much.** The graphics card encodes two pictures, and the upload carries both. The app
  [tests the upload](../server-api.md#testing-the-upload) first. The second picture gets the smaller share, and gives way first when there isn't enough.
- **The server's limits hold for both together,** so one person can't take twice what the host allows.
- **One sound.** The person picks which of the two is heard. Otherwise viewers could hear the same sound twice.
- **Pausing and stopping hold for both.** Hiding one and forgetting the other is the mistake to avoid, so the pause card covers both with one press.
  Each can be stopped alone. If the check for apps isn't sure about one picture, both stop.
- **Older apps** see only the first.
- **Done when:** a game at 60 pictures a second loses no more than 5 % of them while a second window is shared, and a viewer can watch either one alone.
- **Left out:** more than two, sharing two things from Android, and streams from OBS.

## Stream calendar

- **What it does:** you say when you plan to stream and what. It stands on the Streams page, and others can ask to be reminded.
- **It is an [event](../server-api.md#events) with a mark.** Events already have a start, a voice channel, people who come and a reminder 15 minutes before. So there is
  one list of plans, and not two.
- **On the Streams page** the planned ones stand below those that are live, for the next two weeks. "Remind me" is the same as saying yes to the event.
- **Who may plan one:** whoever has `start_streams` in the channel may plan a stream of their own there. Other events still need `make_events`.
  Only the person who plans it, and people with `make_events`, may change it. Each person can have five planned.
- **When the stream starts,** those who asked are told once, even if it starts early. Someone who also gets
  [live alerts](https://github.com/Sinoffate/null9/issues/625) for that person isn't told twice.
- **If nobody streams,** the plan goes away an hour after its start. Nobody is told that it didn't happen.
- **The server can read the title,** like that of any event. Only people who can see the channel see it.
- **Done when:** a planned stream shows in each person's own time, and one reminder and one notice at the start arrive.
- **Left out:** plans that repeat each week, and calendars outside Null9.

## In which order

- **At once:** find out why it sounds bad.
- **At once too:** buttons on your headset, whose trial needs real headphones to finish.
- **After placing people around you:** tune each voice.
- **After the app part of events:** the stream calendar.
- **After the headset buttons:** car mode, because both teach Android that Null9 is in a call.
- **After the pause card:** apps that cover your screen. Its trial is done.
- **Last:** share two things at once. It changes the most, and it needs the covering of chosen apps to work for both pictures.
- What changes `app/lib/call/` merges one at a time, as before.

**Open issues:** the drawings ([#821](https://github.com/Sinoffate/null9/issues/821)), why it sounds bad ([#822](https://github.com/Sinoffate/null9/issues/822)), tuning a voice ([#823](https://github.com/Sinoffate/null9/issues/823)), headset
buttons ([#824](https://github.com/Sinoffate/null9/issues/824)), the trial for apps that cover the screen ([#825](https://github.com/Sinoffate/null9/issues/825)), the
calendar ([#826](https://github.com/Sinoffate/null9/issues/826)) and car mode ([#827](https://github.com/Sinoffate/null9/issues/827)). Building
the check for apps gets its own when `security-engineer` has agreed to the trial, and sharing two things at once when its turn comes.

## What was answered

`security-engineer` said yes to three questions, in the comments on [#837](https://github.com/Sinoffate/null9/pull/837). The conditions are in the plan above:

1. Covering the whole picture is strict enough to start with. "Never" is not a promise that we can make.
2. One device may have two shares, each with its own group, key and share part.
3. A private room with a key that never leaves the device is right for hearing yourself.

The drawings are in [#852](https://github.com/Sinoffate/null9/pull/852).

**What was tried:** only the check for apps ([#883](https://github.com/Sinoffate/null9/pull/883)), on machines without a graphics card and with one screen, and the headset buttons
([#865](https://github.com/Sinoffate/null9/pull/865)), without real headphones. The other facts come from reading our code on 30 December 2026, and
from the pages of Android and Windows.
