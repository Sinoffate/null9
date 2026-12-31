# Trial: a second sound device

For [#649](https://github.com/Sinoffate/null9/issues/649): voices on a headset, and streams and
the soundboard on speakers. Can the echo removal be told what the speakers play, and do picture
and sound stay together? The trial stays on its branch.

**Yes to both,** in simulated rooms. The echo removal takes out a stream on the second device about as
well as it takes out everything on one speaker today, on Linux and Windows. Picture and sound
stayed together for an hour. It needs one small patch to our media library.

## How it works

1. **Out of the library:** a sink on the stream's track gets its sound before WebRTC mixes it, and
   the track's volume in the mix is set to 0. The library allows both already, so this part needs no patch.
2. **To the second device:** `second_player.h` holds about 40 ms and plays a tiny bit faster or
   slower, so that this amount stays the same while the clocks differ.
3. **To the echo removal:** `told_echo_removal.h` stands between WebRTC and its echo removal. It
   shows it the mix together with the stream, and gives only the mix to the first device. This
   needs a small patch to our [own build](../../app/native/webrtc/README.md), in
   `RTCAudioProcessingImpl` of `webrtc-sdk/libwebrtc`. WebRTC itself stays as it is.

The stream's sound and the mix belong to the same 10 ms, because WebRTC asks for both in one go.

## Echo

On Linux, in a simulated room: a call within one program, a speaker 1.5 m from the microphone, and
music on the stream while another person talks on the headset. Levels are in dB, and the empty room is
at -69. Each number is from one or two runs.

| | Stream in the room | What the others hear of it |
| --- | --- | --- |
| Second device, no echo removal | -25 | -25 |
| Second device, echo removal **not told** | -25 | -26 to -28 |
| Second device, echo removal **told** | -25 | **-63 to -66** |
| As today, everything on one speaker | -24 | -65 |

| Told, in a harder room | What the others hear of it |
| --- | --- |
| Clocks of speaker and microphone 250 millionths apart | -63 to -65 in 3 runs (today: -57 to -58) |
| Speaker that distorts | -63 (today: -62) |
| Speaker as loud as it goes, -17 in the room | -53 (today: -58) |
| Speaker that plays 100 ms later | -62 |
| 200 ms later | -63 |
| **400 ms later** | **-31, so it fails** |

- **The player has to keep an even speed.** The first player here kept changing it a little, by up to 600
  millionths. With clocks that differ, five runs with it then gave -49 to -64. The one here now finds
  the pace of both sides and stays within 60 millionths of what is needed.
- **The first seconds.** After the start it takes 3 to 5 seconds until the echo is gone, against 3
  today. The loudest second is at -29 to -30 when told, and -36 to -37 today.
- **Talking over a stream costs speech,** as it does today. With a stream as loud as the person, 54 to
  58% of the speech came out at least 10 dB quieter, against 70 to 74% on one speaker today. With a
  stream 10 dB quieter it was 27% against 39%. Without a stream it was nothing.
- **With the noise removal and automatic volume of WebRTC** on, the picture is the same: -59 told,
  -66 today, and -19 not told, because the automatic volume then turns the echo up. The app's own
  noise removal was not in the test.
- **Telling it only about the speakers,** and not about the voices on the headset, gave no clear gain:
  -59 to -71, and as much lost speech. It would fail for a headset that the microphone hears.

On Windows, on a GitHub machine with one virtual cable as speaker and microphone. There is no room and
no second device in it, but the stream has a player of its own, of which WebRTC knows nothing. Two runs
each:

| | What the others hear of the stream |
| --- | --- |
| No echo removal | -22, -22 |
| Not told | -22, -22 |
| **Told** | **-88, -64** |
| As today | -97, -97 |

## Picture and sound

One hour on Linux on 31 December 2026, still with the first player, with a flash and a beep every 5 seconds. The second device's clock ran 150 millionths
fast, which adds up to 540 ms in an hour. How much later the sound came than the picture:

| | Minutes 1 to 3 | In the middle | At the end | Pauses in the sound |
| --- | --- | --- | --- | --- |
| First device, through WebRTC | 33 ms | 28 ms | 28 ms | 1 |
| **Second device, following its clock** | 79 ms | 56 ms | 56 ms | 1 |
| Second device, not following | 62 ms | 34 ms | 33 ms | 25 |

- **The second device is about 30 to 45 ms later than the first,** and stays there. After the first minute it
  was never more than 90 ms behind the picture. ITU-R BT.1359 puts the point where people notice late sound at about 125 ms.
- **The one pause** lasted 15 ms and was on all three at the same moment, so it does not come from
  the second player.
- **Without following the clock,** the sound ran out every 2 to 3 minutes. With a slow clock it would
  get later and then jump instead.
- **Ten times that difference** (1,500 millionths) went well for 4 minutes too, apart from two pauses at the
  start.
- **A real device adds its own delay,** which WebRTC knows only for the first device. A Bluetooth speaker
  can add 100 to 200 ms, and the sound is then late.

## Recommendation

**Build it,** for people with speakers too, and not only for those whose microphone doesn't hear them.

1. Put `ToldEchoRemoval` into our build of the media library as a patch, together with the one for
   rewind and instant clips. It needs one new function that takes 10 ms of sound.
2. Always tell the echo removal both: what the headset plays and what the speakers play. Tell it after
   volume, deafening and mutes, so that it hears what is really played.
3. Take the player from here, with 40 ms held, and measure it again on real devices.
4. Say in the settings that a Bluetooth speaker can bring echo and late sound. Up to 200 ms of extra delay worked, and
   400 ms did not.
5. Before it ships, try it with real speakers on Windows and Linux.

## Not tried

- Real speakers, headsets, rooms and ears. All of this is simulated or a virtual cable.
- Two real devices on Windows, and a Bluetooth speaker.
- The app itself, its encryption, and a call through LiveKit.
- Unplugging the second device, and switching while a stream plays.
- Sharing the sound of the whole computer meanwhile. Null9's own player should be left out of that,
  because it is in the same program.

## How to run it

On Linux with PulseAudio, `libpulse-dev`, `libx11-dev`, `libglib2.0-dev` and clang 21 or newer. Set up
[tests/media](../media/README.md) first, because this uses its sounds and its Python.

```sh
python3 -I ../../app/share_part/prepare_kit.py
CXX=clang++-21 python3 build.py /tmp/second
../media/.venv/bin/python run.py /tmp/second /tmp/results        # 6 minutes, all rooms
../media/.venv/bin/python run.py /tmp/second /tmp/results alone "told both"
../media/.venv/bin/python hour.py /tmp/second /tmp/results       # An hour
```

`CLEAN=1` adds WebRTC's noise removal and automatic volume. `room.cc` is the room: each device is a
pipe of PulseAudio that is read or filled at the pace of its own clock. On Windows, the workflow
"Second device trial" runs `windows.py`.
