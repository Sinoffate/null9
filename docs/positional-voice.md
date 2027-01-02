# Positional voice

A trial for [#594](https://github.com/Sinoffate/null9/issues/594), on 30 December 2026: can each
listener hear the others from the side where they put them? **Yes, with the media library as it
is, and without a delay that can be measured.**

The app does it on Windows, Linux and Android, in test versions with "Try what comes after 0.5.0".
The rest of this page is the trial, but for the next part.

## In the app

- **Where:** "Place people around you" in the menu of the speaker during a call. It is off until
  someone turns it on. [The screens](design/sound-screens.md#placing-people-around-you) say how it works.
- **Places stay on the device,** with the app's other settings, and go away with the account.
- **The server can't tell who was placed.** It sees how many channels someone asks for. So the app
  asks for two for every voice of a call or for none, whether anyone has a place or not. It
  does see that someone's app has this feature.
- **The sound** changes in `app/native/placed_voice.h`, with a fade of 10 ms after each move.
  Recordings get the original.
- **A speaker with one channel** switches it off for as long as it lasts. The app looks every 2
  seconds. On Android that is a Bluetooth headset, unless it has LE Audio, and the phone held to the ear.
- **On Android, calls play in two channels** only for who tries what comes after 0.5.0. The media library
  reads that once, when the app first uses it. So someone who turns the switch on after a call has to start the
  app again. `app/android/build.gradle.kts` adds the line that does it to `flutter_webrtc`, and stops the
  build when that part of `flutter_webrtc` has changed.
- **Checked in real encrypted calls** through LiveKit on Linux, with a virtual speaker, by
  `app/integration_test/places_test.dart`. A tone of 1,500 Hz was 2.5 times as loud in the near ear, as the model
  says it should be.
- **After each new version of `flutter_webrtc` or the media library,** run
  `app/integration_test/placed_voice_test.dart`, on Windows and Android too. It needs no server. On a GitHub
  machine with Windows and a virtual sound cable it measured the same as on Linux, 2.5 times. So did
  emulators with Android 10, 14 and 16, in what the app gave Android to play.

## What works

| | Left, middle and right | Extra delay | Tried on |
| --- | --- | --- | --- |
| **Windows** | Yes | 0.02 ms | A GitHub machine with a virtual sound cable |
| **Linux** | Yes | 0.02 ms | A cloud machine with a virtual speaker |
| **Android** 10, 14 and 16 | Yes, once the app plays in two channels | 0.02 ms | Emulators |

- **The test:** a call within one program, with three voices placed left, in the middle and right.
  It used the library files that the app uses, but not the app itself, its encryption or a
  LiveKit server.
- **Delay:** one voice went back and forth between placed and not placed during one call. Its start
  moved by 0.02 ms, which is one sample of sound. A voice reaches the far ear up to 0.66 ms
  later than the near one, because that is part of how people hear direction.
- **Nobody has listened to it.** All of this is measured.

## How it works

1. The app asks for two channels of Opus for each voice that it receives. `withStereo` in
   `app/lib/call/constant_bitrate.dart` does that already for the sound of shares. People go on
   sending one channel, and the library gives the listener's app the same sound twice.
2. The app adds a sink to each voice (`AudioTrackSink`), as recording does. Every 10 ms the library
   hands it the decoded sound, before volume, mixing and the limiter.
3. The sink changes the two channels right there: a later and duller sound for the far ear. The
   trial used the model of a round head by Brown and Duda (1998), about 15 lines of our own code
   without recorded data.

This all happens after decryption, on the listener's device. Nothing about it is sent, so the
server and the others can't know where someone was put.

| Also measured on Linux | Result |
| --- | --- |
| Volume of a person | Works as before, also for a placed voice |
| Three voices as loud as possible | The library's limiter still works: 0.4% distortion, 0.5% without placing |
| Echo of a speaker | Removed as well as without placing after 12 seconds, but not before. See below |
| Work | 0.004 to 0.04 ms for each voice every 10 ms |

## What the app has to take care of

- **Never write into a silent frame.** When a voice has stopped, the library hands every sink the
  same shared piece of silence. Writing into it could put noise into other voices. A frame of
  zeros only has to be left alone.
- **It relies on something the library does not promise.** The sink gets the library's own memory,
  marked as read-only in C++. A new version could hand out a copy, and placing would silently stop.
  So a test has to check it with each new version of `flutter_webrtc`. If it ever stops, a small
  patch to [our own build](../app/native/webrtc/README.md) can offer it properly on Windows and
  Linux. For Android we have no build of our own.
- **People with speakers can send an echo for a few seconds.** In three runs of three, the echo
  came back 8 seconds after the sound began, 15 to 21 dB quieter than before removal, and was
  gone after 4 seconds. Without placing, that did not happen. The likely reason is that echo
  removal starts over once it notices two different channels. So offer this for headphones only.
- **Moving someone needs a short fade,** or it clicks. The trial did not have one.
- **Recordings:** a sink that was added after ours hears the placed voice, one before it the
  original. Recording has to get the original.
- **The sign for who is talking** measures the loudness after this step. A placed voice is up to
  twice as loud in the near ear, so the limit has to allow for that.
- **Android plays calls in one channel by itself.** The app has to ask for two
  (`setUseStereoOutput`), which `flutter_webrtc` only does together with turning its voice
  processing off. So this needs a change of ours to its Android part, as above.
- **One-channel headsets can't do it.** Many Bluetooth headsets switch to one channel while their
  microphone is in use. Everyone is then heard in the middle, with the sound a little changed. The app
  should notice this, and leave the voices alone.

## The other way, and why not

The library also lets an app change the finished mix just before it is played
(`SetRenderPreProcessing`). That worked on Windows and Linux too, but is worse. While the microphone
was open, the library ran this step at 32,000 samples a second on Linux and 16,000 on Windows
instead of 48,000, which would cut off high tones there. The test on Windows did not have the app's
[own echo removal](voice-settings.md#echo-removal-on-windows), which may be why it was lower. The step
also comes after the limiter, so three loud voices had 14% distortion until the trial added
a limiter of its own.

## Still to try

- Real headphones and ears: whether left and right are clear, and whether front and back need more.
- Real computers with Windows and real sound cards.
- Real phones, with wired and with Bluetooth headsets.
- A call through LiveKit in the app itself, with its encryption, on Windows and Android.
