# Headset trial

This shows what the buttons of headphones send during a call, on Android and Windows, for
[#824](https://github.com/Sinoffate/null9/issues/824). Nothing here is part of the app. Both
programs use the microphone as a call does and throw the sound away. They connect to nothing.

- `android/` is a small app, and scripts that press buttons on Android's emulator: wired ones, and
  those of Bluetooth headphones that are only a program.
- `windows/` is a small program for Windows.

## Result

**It works on Android, also with the screen off, and Windows 11 lets Null9 use its call control.**
No real headphones have been tried yet. See [what is not known](#what-is-not-known).

Measured on 2026-12-31 on GitHub's machines, with Android 16, Windows 11 and Windows Server 2025.

### Android

Android has two ways to pass on a button, and an app can use only one at a time:

- **As a player,** like an app for music.
- **As a phone call.** The app tells Android that it is in a call, as apps for calls can since
  Android 8. Android learns that there is a call, and not with whom.

| Button | As a player | As a phone call |
| --- | --- | --- |
| Call button on a cable, short | Arrives | Arrives as "hang up" |
| Call button on a cable, long | Arrives, with the screen off only once it is let go | Android mutes the whole phone, and says so |
| Play or pause on a cable, one button for both | Arrives | Arrives as "hang up" |
| Play or pause on a cable, a button for each | Arrives | Nothing |
| Call button over Bluetooth | **Nothing** | Arrives as "hang up" |
| Play or pause over Bluetooth | Arrives | Nothing |
| Redial over Bluetooth | Nothing | Nothing |
| Mute key of a keyboard | Android mutes the whole phone | Android mutes the whole phone |

- **Over Bluetooth as a player,** the emulator didn't open the sound channel of calls. Real
  headphones could differ there.
- **The screen makes no difference.** Everything that arrives also does with the screen off, and
  the microphone keeps working.
- **"Hang up" is only a wish.** The app decides what it does, and the next press arrives too. So
  "Nothing in Null9" can be promised.
- **Android can mute the microphone for every app:** as a phone call with a long press on a cable,
  and always with a keyboard's mute key. Someone who unmutes in the app would stay silent then. So
  the app has to take the first one back. After the mute key, `isMicrophoneMute` still says no. Only
  the app's own recording says that Android silences it.
- **A ringing phone comes first, both ways.** The button answers it, and Null9 gets nothing that it
  could take for "unmute". As a phone call, Null9 must allow being put on hold. Otherwise the press
  ends its call and doesn't answer the phone.
- **After a phone call, Android leaves the other call on hold.** The app has to notice the end by
  itself. Over Bluetooth, presses arrive again only once it tells Android about a new call.
- **A press arrives within a tenth of a second,** measured from the made-up button. A long press
  takes half a second, because Android waits to see that it is one.

### A phone that rings

Null9 [makes way for a phone call](../../docs/security-model.md#making-way-for-a-phone-call) as soon as
Android says that the phone rings. Measured on 2027-01-01 on the emulator, during a call of the
trial, six times ringing and three times talking for each Android:

| From | To | Android 9 | Android 16 |
| --- | --- | --- | --- |
| The phone begins to ring | Android says so | 0.2 to 0.4 s | 0.1 to 0.5 s |
| The person hangs up | Android says that the phone is free | 0.6 to 0.8 s | 1.1 to 2.3 s |

- **Between ringing and talking** the phone never looked free.
- **A phone that rings silently** isn't noticed. Android says it only once the person answers.
- **These machines are slow.** What Null9 promises still has to be measured on real phones: nothing
  is sent from half a second after the ringing starts, and the call is heard again within two
  seconds after hanging up.

### Windows

| Way | Windows 11 | Windows Server 2025 |
| --- | --- | --- |
| Call control, for the call and mute buttons | Works, also for a program without an installed package | Not there |
| Player buttons | Arrive after 16 to 150 ms | Arrive |
| Telephone buttons of USB headsets, read directly | Windows allows it | Windows allows it |

- **The call control says "unmute" by itself,** when the app starts to listen and when a call
  begins. Nobody pressed anything. The app must not open the microphone for it.
- **Windows keeps its own count of muted or not,** so the app has to tell it about every change.
- These machines have no headphones. So the table says what Windows allows, and only the player
  button was pressed.

## What this means for the app

- **On Android, Null9 is a phone call** while a headset is connected, the person is in a call and
  has chosen something for the button. "Use the play button" makes it a player instead, because
  the two don't work together.
- **On Windows, Null9 uses the call control,** and the player buttons too if the person wants that.
  Both work together. Without a call control, only the play button works.
- **A press never opens the microphone of someone whom a moderator muted.** The button does what
  the button on the screen does, which is nothing then.

## What is not known

Only real headphones show this:

- **What each one sends.** Many have one button, which sends "call" during a call and "play"
  otherwise. Some keep the button for themselves, or for an assistant.
- **Bluetooth on Windows.** Whether the call control gets the call button of Bluetooth headphones,
  and of USB headsets.
- **Windows 10.** None of GitHub's machines has it.
- **Phones by makers that change Android,** and whether the sound of a call stays on the headphones
  while Null9 is a phone call.
- **The real delay.** The trial can't measure the way through the air.

### Headphones that were tried

None yet. #824 needs three kinds, such as a cable, Bluetooth, and USB.

| Kind | System | What arrived |
| --- | --- | --- |

## Try it with real headphones

1. Open the newest run of
   [Headset trial](https://github.com/Sinoffate/null9/actions/workflows/headset-trial.yml), and
   download `headset-trial-android` or `headset-trial-windows`. You must be signed in to GitHub.
2. **On Android,** connect the headphones, open the app and choose "As a phone call". Press each
   button, short and long. Turn the screen off and do it again: a tone answers each press that
   arrives. Then choose "End" and do the same with "As a player".
3. **On Windows,** connect the headphones and start the program. Press each button, short and long,
   and also while another window is in front.
4. Choose "Copy the list" and send it with the kind of headphones. The list has the model of an
   Android phone and the maker's number of a USB headset, but no names that people gave their
   devices.

## Run it on the emulator

The workflow [headset-trial.yml](../../.github/workflows/headset-trial.yml) has every step. With a
running emulator that has Bluetooth, and the built app:

```sh
tests/headset/android/build.sh out
python3 -I tests/headset/android/on_emulator.py out/headset-trial.apk
# How soon Android says that the phone rings, and that it is free again.
python3 tests/headset/android/phone_on_emulator.py out/headset-trial.apk
# Made-up Bluetooth headphones. Needs the packages in requirements.txt.
python3 tests/headset/android/bluetooth_on_emulator.py
```

After a change in `requirements.in`, write `requirements.txt` again as its first lines say.

The Bluetooth headphones are made with [Bumble](https://github.com/google/bumble) (Apache 2.0). It
is used only here, and no part of it is in the app.
