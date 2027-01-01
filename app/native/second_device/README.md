# Streams on a second sound device

WebRTC plays everything on one speaker. This plays the sound of some tracks on another one, so
that a stream can be on the speakers while the voices are on a headset. It is for Windows and
Linux.

The sound of a track is taken just before WebRTC mixes it, and WebRTC's own volume for that
track is set to 0. Two things then need care:

- **The microphone hears both speakers.** So the echo removal has to know what this one plays.
  [`other_device.patch`](../webrtc/README.md) in the media library makes that possible.
- **No two devices have quite the same clock.** Without care, the sound would run out or come
  later and later. So about 40 ms wait here, and are played up to 0.2% faster or slower to keep
  it at that. Nobody hears that difference. If one of the two stands still for a moment, as on
  a busy computer, this goes back to the same delay in one jump.
  Its thread goes before other work where the system allows that, like WebRTC's own.
- **The system can stop taking sound**, without an error. After 5 seconds this says that it has
  failed, and the app plays the streams where the voices are.

| File | What is in it |
| --- | --- |
| `second_device.h` | What the app calls |
| `track_sound.h` | One track, with its own volume |
| `sound_sum.h` | Adds up the tracks |
| `second_player.h` | Follows the second device's clock |
| `windows.cc`, `linux.cc` | The speaker itself |
| `second_device_test.cc` | The test |
| `windows_macros_test.cc` | Compiles the headers as the app does on Windows |

[The trial](https://github.com/Sinoffate/null9/issues/649) measured how much echo is left.

## Test

```sh
cmake -S . -B out && cmake --build out && out/second-device-test "Name of a speaker"
```

It lets clocks differ for some simulated minutes, then plays a quiet tone for three seconds on
the named speaker. The name is as in the app on Linux, and the speaker's ID on Windows. Without
a name it ends with 77 and has played nothing. "Second device" runs it on GitHub, on Windows
without a speaker.

## Limits

- In the first 3 to 5 seconds of a stream, the others hear more of its echo than with one
  speaker. In the trial, the loudest second was about 7 dB louder.
- If the second device plays more than about 200 ms after the first, as some Bluetooth speakers
  do, others can hear an echo. In the trial, 200 ms worked and 400 ms did not.
- On Linux, the sound server moves the sound to another speaker by itself if this one is
  unplugged. The app has to notice that from the list of speakers.
