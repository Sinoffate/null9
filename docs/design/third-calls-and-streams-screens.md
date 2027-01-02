# Screens for bad sound, car mode and planned streams

**Status:** Proposals for [#821](https://github.com/Sinoffate/null9/issues/821). Only [finding out why it sounds
bad](#find-out-why-it-sounds-bad) and [planned streams](#planned-streams) are built. The project owner has not seen the
drawings yet. What each part does comes from the plan in
[pull request 837](https://github.com/Sinoffate/null9/pull/837), which the project owner agreed to. What the screens
added is listed under [beyond the plan](#beyond-the-plan).

The rules from [main screens](main-screens.md) and [everyday calls](everyday-call-screens.md#rules-for-these-screens) hold
here too. Sharing two things at once is not drawn, because it is decided last. The phones are drawn at 360 by 640, which is a small one.

| Part | Built in |
| --- | --- |
| [Find out why it sounds bad](#find-out-why-it-sounds-bad) | [#822](https://github.com/Sinoffate/null9/issues/822) |
| [Car mode](#car-mode) | [#827](https://github.com/Sinoffate/null9/issues/827) |
| [Tune a voice](#tune-a-voice) | [#823](https://github.com/Sinoffate/null9/issues/823) |
| [The button on a headset](#the-button-on-a-headset) | [#824](https://github.com/Sinoffate/null9/issues/824) |
| [Apps that cover your screen](#apps-that-cover-your-screen) | After the trial in [#825](https://github.com/Sinoffate/null9/issues/825) |
| [Planned streams](#planned-streams) | [#826](https://github.com/Sinoffate/null9/issues/826) |

## Where to find them

| What | On a computer | On Android |
| --- | --- | --- |
| Find out why it sounds bad | In the panel behind the ping of a call. Without a call, Settings, "Voice and sound" | The same |
| Car mode | Not there | "More" on the page of the call, and "Join in car mode" in the menu of a voice channel. Its switches are in Settings, "Voice and sound" |
| Tune a voice | A button beside the person's volume, in their menu | Not there, until [placing people](../positional-voice.md) works there |
| The button on a headset | Settings, "Voice and sound". Windows only | The same |
| Apps that cover your screen | Settings, "Streams", and a link in the window for sharing a whole screen. Windows only | Not there |
| Planned streams | The Streams page, below those that are live | The same |

There is no new button in the main window. "More" on Android is full, so "Step aside" and "Whispers" move into one entry there,
"Talk to a few". It is the same on a computer. Someone who may use only one of the two finds that one in "More" itself.

## Find out why it sounds bad

Built in [#822](https://github.com/Sinoffate/null9/issues/822). [Main screens](main-screens.md#finding-out-why-it-sounds-bad)
says how it works in the app. Three things differ from what is below:

- "Your voice is distorted" never shows on Android, where the app can't tell.
- "You may not speak in this channel" is new, for someone whose roles don't let them talk there.
- "Nothing wrong so far" is new, for when Null9 could not check everything. It says what is missing.

![The button in the panel behind the ping](desktop-check-find.png)

The button is always in the panel, not only when the ping has a warning.

![Saying a sentence](desktop-check-say.png)

![The result](desktop-check-result.png)

- **Three steps:** the person says a sentence, Null9 measures the way to the server, and the person hears the sentence come back.
- **"Did you hear yourself?"** is a question, because no program can tell whether speakers are on.
- **One sentence on top** says what is wrong, and the line below it what to do. If more is wrong, the next one stands under "Then".
  The three lines below show what was checked.
- **It never changes a setting by itself.** A button leads to the choice of microphone or speaker.
- **"Close" is the main button** of the result. "Copy the result" copies text, and sends nothing.

![Before, the question, all well, two things, muted, no server, not private, the copied text, and an old server](desktop-check-states.png)

### The microphone during the check

- **The others don't hear the person,** from "Start" until the result shows. The window says so first, the call panel says "Muted during
  the check", and the others see the usual sign for muted.
- **When the result shows, the microphone is as it was before.** If that means open, "Others hear you" comes back and the sound for
  unmuting plays, so that nobody misses it.
- **"Mute" and "Unmute" in the call panel** count more than the check. "Unmute" stops the check and opens the microphone for the call.
  Someone who mutes meanwhile stays muted.
- **If the check breaks off,** because of a lost connection, a crash or the test not being private, the person stays muted until they
  unmute.
- **Someone muted by a moderator** can run the check, and stays muted.
- **"Stop", the cross and Escape** end it at once. The private room is gone then, and nothing of the sentence is left.
- **The other voices are silent** while the sentence is played back. Someone who is deafened is asked to undeafen first.
- A screen reader says "Say a sentence", "Did you hear yourself?" and then the result with what to do. It is silent while the person speaks.

### The sentences

The first one in this order that fits is on top. The numbers are rounded to whole ones.

| What was found | What is wrong | What to do | Button |
| --- | --- | --- | --- |
| The test had someone else in it | The check stopped, because it was not private | Someone else was let into it, and Null9 stopped sending at once. You are still muted. Tell whoever runs this server. | Unmute |
| The server doesn't answer | Null9 can't reach the server | Open any web page. If that fails too, the trouble is your internet connection. If not, ask whoever runs this server. | |
| The system gives no access | Null9 may not use your microphone | Allow it in your system's settings, and check again. | Open the settings |
| No microphone | No microphone is connected | Plug one in, or choose another one. | Choose a microphone |
| Only silence arrives | Your microphone sends only silence | Look for a mute button on your headset or its cable. | Choose another microphone |
| Muted by a moderator | A moderator muted you | Your microphone works. Ask a moderator to let you talk again. | |
| Muted in the call | You are muted in the call | Your microphone works. Unmute, so that the others hear you. | Unmute |
| Deafened in the call | You are deafened | That is why you hear nobody. | Undeafen |
| Very quiet | You are very quiet | Move closer to the microphone, or turn it up in your system's sound settings. | Choose another microphone |
| Too loud | Your voice is distorted | Your microphone is set too loud. Turn it down in your system's sound settings. | Choose another microphone |
| "No" to the question | You did not hear yourself | Turn up the volume, or choose another speaker. | Choose another speaker |
| From 2 of 100 packets lost, on Wi-Fi | Your Wi-Fi loses 6 of 100 packets | Try a network cable, or go closer to your router. | |
| The same on a phone | Your Wi-Fi loses 6 of 100 packets | Go closer to your router, or try mobile data. | |
| The same on mobile data | Your mobile connection loses 6 of 100 packets | Try Wi-Fi, or a place with better reception. | |
| The same on a cable, or if the kind is not known | Your connection loses 6 of 100 packets | Restart your router. If it stays, ask your internet provider. | |
| The upload is slower than voice needs | Your upload is too slow | Stop what else is uploading, such as a backup or a stream. | |
| Jitter from 40 ms | Your connection is uneven | Others hear you with gaps. Stop large downloads, or try a network cable. | |
| A ping from 250 ms | Your way to the server is long | Others hear you a quarter of a second late or more. If you use a VPN, try it without. | |
| "Yes, but badly", and nothing else | Your speakers may be the reason | Headphones over Bluetooth sound worse while their microphone is in use. Choose another microphone or speaker. | Choose another speaker |
| Nothing | All is well on your side | If someone still sounds bad, the trouble may be at their end. Ask them to run this check. | |

- **The limits** for loss, jitter and ping are those of the [panel behind the ping](main-screens.md#the-details-of-the-voice-connection). Those for "very quiet"
  and "distorted" are in [voice settings](../voice-settings.md#when-a-check-calls-a-voice-too-quiet). How much upload voice needs is for `network-engineer` to measure.
- **On Windows, Linux and Android** "your system's sound settings" is a link where the system lets an app open them.
- **The copied text** has the sentence, the numbers, the system and the version. It has no names, no address, no server and no names of
  devices, because people name those after themselves.

![The check without a call, in the settings](desktop-check-settings.png)

**Without a call** it checks the way to the server whose tab is open, and says which one that is. "Test my microphone" stays, for someone who only
wants to hear their microphone.

![The check on Android](android-check.png)

| From | What |
| --- | --- |
| The voice path | The level of the microphone, and whether anything but silence arrives |
| | Loss in both directions, jitter, ping and upload during the test |
| | The sentence, back from the server, and whether anyone else was in the room |
| The system | Whether the device is on Wi-Fi, a cable or mobile data |

## Car mode

![Muted, talking, in a tunnel, and after leaving](android-car.png)

- **Two buttons fill the screen.** The microphone is on top and takes two thirds, "Leave" is at the bottom. The place, the size, the
  color and the sign all differ, so one glance is enough. The gap between them does nothing.
- **The upper button always goes on, the lower one always ends.** After leaving, they are "Join" and "Close", in the same places. So a call can
  be left by mistake and joined again without looking for anything.
- **A press counts when the finger lifts,** and only if it is still on the button. Holding it longer does nothing else.
- **Each press answers without the screen:** the phone vibrates, once for muted and twice for open, and the sounds for muting and unmuting play.
  After leaving, the voice says "You left Workshop".
- **The line at the top is for when the car stands.** Nobody needs to read it. It has "Encrypted" as its lock, the channel, and a cross that closes car mode and
  stays in the call.
- **There is no "Deafen" here.** This is the one page of a call without it, because a third button would make all of them smaller. The volume keys of the
  phone and the car work.
- **The colors are those of the app,** so "Unmute" is yellow here too. It uses the dark colors in every theme, so that it doesn't dazzle at night.
- **The screen stays on.** If the person turns it off, the call and the reading go on.

![Sideways](android-car-sideways.png)

![Muted by a moderator, a problem with encryption, a phone call, and out of the call](android-car-states.png)

- **What a sign says elsewhere is said aloud here,** once: a problem with encryption, a moderator's mute, being moved or taken out, and a lost connection.
- **Without a connection,** both buttons work. The voice says "No connection. Null9 keeps trying", and later "You are back". The microphone is then as
  the button shows it.
- **Questions from the call panel** wait until car mode is closed, except for those about encryption or being moved. A knock isn't read aloud, and the others in the call
  can let that person in.
- **With large text** the words get larger until they fill the button. A screen reader reads "Unmute, button" and "Leave, button".

![More, joining from the channel, the first start, and the settings](android-car-start.png)

- **"Traffic comes first"** stands on the page before the first start, and never again. After that, one press on "Car mode" starts it. Null9 calls it safe nowhere.
- **It starts muted.** A watched stream, one's own camera and one's own share end. The page says so before.
- **Reading aloud** follows the rules of [reading messages aloud](https://github.com/Sinoffate/null9/pull/767). Many messages at once become a number. Whoever comes and goes is
  named with "Mako is here" and "Mako left". Several within a few seconds become a number too.
- **Private messages** are read only with their own switch, which starts off, and never while the microphone is open. Otherwise the call could hear them from the
  speakers of the car.

### Starting with the car

- **"Start when my car connects"** starts off. The picture shows it turned on. Turning it on asks which of the paired Bluetooth devices is the car.
- **During a call** it mutes the person, says "Car mode. You are muted", and starts reading. If Null9 is in front, the page opens too. Otherwise a
  notification does it with one press, because Android [doesn't let apps open a page from the
  background](https://developer.android.com/guide/components/activities/background-starts).
- **Without a call it does nothing.** It never joins one.
- **When the car disconnects,** nothing opens or closes. The person stays muted if they were.

| From | What |
| --- | --- |
| The phone | Its own voices for reading, the paired Bluetooth devices, whether it rings |
| The app | Everything else. The server learns nothing about car mode |

## Tune a voice

![Tuning the voice of a person, beside their volume](desktop-tune.png)

- **It opens from the volume,** where someone goes who finds a voice unpleasant. The window doesn't cover the call and stays open while the person listens.
- **Everything is heard at once.** There is no "Save".
- **"Less hiss" and "Clearer" move the sliders,** so people see what they do and can go on from there. How far they move is for `network-engineer`
  to choose by listening. The numbers in the picture are examples.
- **"As sent"** puts all three in the middle. Each slider also stops in the middle for a moment when it is dragged past.
- **The button in the menu is yellow** when the voice is tuned. Its tooltip and the screen reader say "Tune this voice. It is tuned now".
- With the keyboard, each arrow key is 1 dB. A screen reader reads "Low tones, 3 dB less".

![At first, less hiss, by hand, volume at zero, a failure, and the button](desktop-tune-states.png)

It needs nothing from the server. The choice stays on this device, like the [places of people](sound-screens.md#placing-people-around-you).

## The button on a headset

![What the button does](desktop-headset-settings.png)

- **"Nothing in Null9" is chosen at first.** So no headset can open a microphone before its owner has chosen that. The picture shows it after a choice.
- **"Try the button"** is there because headsets differ, and nobody can know beforehand what theirs sends. During a call the test changes nothing for the others.
- **There are always sounds** for open and for muted, also if the sounds for muting are turned off for other ways.
- **"Leave the call"** is for people who expect what a phone does.

![At first, trying it, it works, the play button, nothing, and muted by a moderator](desktop-headset-states.png)

![The same on Android, and the locked phone](android-headset.png)

- **On the locked phone** the notification of the call says "Your microphone is open" or "You are muted", so that a press in a pocket can be seen. It has no names.
- **While the phone rings,** the button belongs to the phone.
- **On Android, the switch says "Use the play button instead".** Android passes on the call button and the play button in two ways that don't
  work together, as the [trial](../../tests/headset/README.md) found. The picture still says "too", which is right only on Windows.
- **"Try the button" on Android** waits for the call button first and then for the play button, and says which one it waits for and how long.
- **"Nothing in Null9" holds on both systems.** Neither ends the call by itself when the button is pressed.
- **On Linux** the part is not there.

It needs nothing from the server.

## Apps that cover your screen

It is built only if its trial works and `security-engineer` agrees.

![The list, and what it can't hide](desktop-covering-settings.png)

- **It never says "never".** `security-engineer` asked for that: a word that promises too much makes people careless. The heading says what
  happens, "Apps that cover your screen".
- **"This can't hide everything"** is always open, right below the list, and not behind a link:
  - a web page in a browser, such as mail in a tab
  - a notification that another app shows
  - what one of these apps plays while no window of it is open
  - what someone copies from one of them into another window
- **It says what is safer,** too: sharing a single window.
- **The list starts empty,** and Null9 suggests no app. It would have to look through what is installed.

![Sharing a whole screen](desktop-covering-share.png)

- **The window for sharing** says which apps are on the list and that it can't hide everything, each time a whole screen is chosen. For a single window the line is not there.

![The sign on the shared screen](desktop-covering-sign.png)

- **The sign stands on the shared screen,** at the top, as long as the card does. It never takes the focus, and lets clicks through. It must not be in the shared picture
  itself, or viewers could read the name of the app in the last one.
- **On a second screen** the call panel says the same.

![The call panel, seen again, a failure, what viewers see, one window, an empty list, Wayland, and choosing](desktop-covering-states.png)

- **Viewers see the ordinary pause card.** It doesn't say that an app is open, or which one.
- **If the check fails, the picture stops** and waits for the person. "Try again" goes on only after a clean check.
- **When the app is gone,** the picture comes back by itself. The panel says "Viewers see your screen again", because that is when someone has to know it.
- A screen reader says "Viewers see the pause card, because Mail is open", and "Viewers see your screen again".
- **In the log, in "Copy the result" and in a debug log** the names of these apps never stand.

It needs nothing from the server.

**As built:** an app has the first letter of its name instead of its icon. The call panel has no second button to stop, because "Stop" is right
below. If Windows doesn't say whose window it is, the sign and the panel say that. The box about what it can't hide also names the
taskbar and programs that show other windows. If a share that runs already can't be checked, the settings say to start it again.

## Planned streams

![Planned streams below those that are live](desktop-planned-streams.png)

- **"Planned" stands between the live streams and the ended ones,** with the next one first. It covers two weeks. Someone who plans further ahead finds
  their own under "Events" until then.
- **"Start a stream" stays the main button.** "Plan a stream" beside it is quieter.
- **"Remind me" is not secret,** other than "Tell me when they go live". It is the same as saying yes to an event, so everyone who sees the plan sees who wants to watch. The
  message after the press says that, with "Undo".
- **The line "Streams"** counts only those that are live.

![Planning a stream](desktop-planned-make.png)

- **On the page "Events"** a planned stream stands in the list with "Stream" as its mark. "Plan" there has "A stream", which opens this same window.
- **The channels to choose** are those where the person may stream.

![One's own, starting it, its menu, a reminder, the notices, a new time, the limit, and nothing planned](desktop-planned-states.png)

- **"Start it"** is there from an hour before. It opens the usual window with the title and the channel, and shares nothing by itself.
- **Starting a stream the usual way** asks with a switch whether it is the planned one, if a plan for this channel is within an hour. It starts on.
  The window for a share in a call asks the same, and starts off, because such a share is often meant for the people there.
- **Without a reminder to come,** the message after "Remind me" says so: that the person is told at the start, when less than 15
  minutes are left, or that their reminders are off in the settings.
- **While it is live,** it moves up to the live ones, and is no longer below.
- **Someone who may not stream** sees plans and "Remind me", but no "Plan a stream". If nothing is planned, they don't see the part at all.
- **In streamer mode** the reminder and the notice follow the [rules for live alerts](everyday-call-screens.md#when-it-happens): nothing comes, or it names nobody.

![Planned streams, planning one, and the locked phone on Android](android-planned.png)

| From | What |
| --- | --- |
| The server | Planned streams of the next two weeks, for channels that this person can see, and who wants to watch |
| | Whether this person may plan one in a channel, and how many they have |
| | One reminder 15 minutes before, one notice at the start, and changes of the time |

## In the other interfaces

They need a way in, and nothing new to look at. The check, the settings, tuning a voice and the Streams page open in the normal view. "Car mode" comes with the
list "More", and looks the same in every interface. That an app covers the screen comes through the shared notices, and so does a check that stopped.
The command line gets `/check`.

## Beyond the plan

These points came up while drawing. `planner` and `security-engineer` have agreed to all of them.

1. **If the check breaks off, the person stays muted.** The issue says that the microphone is as before when the test ends. We read that as a test that ended as it should.
2. **Unmuting during the check stops it.**
3. **Car mode ends one's own camera and share too,** not only a watched stream.
4. **Private messages are never read aloud in the car while the microphone is open,** or while it isn't certain that it is closed.
5. **Car mode has no "Deafen".** The [map of places](where-things-go.md#rules) has it as the one exception.
6. **Starting with the car** mutes and reads, but can't open the page while another app is in front.
7. **The button on a headset does nothing at first.**
8. **"Remind me" says that others can see it.**
9. **The app's name is only on one's own screen,** never on the card.
