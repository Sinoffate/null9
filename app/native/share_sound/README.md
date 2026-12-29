# Sound of a shared screen

Records the sound of this computer for a screen share, and leaves out everything that Null9
plays. If the call were in it, the people watching would hear themselves. Worse, people who
only watch the share, and hold no key of the call, would hear the call.

| What is shared | What is recorded |
| --- | --- |
| A whole screen | All sound but that of Null9 and of every program it started |
| A window | Only the sound of that window's program and of what it started |

- **Windows** records with
  [process loopback](https://learn.microsoft.com/en-us/windows/win32/api/audioclientactivationparams/),
  which Windows has since version 2004. On older versions there is no sound.
- **Linux** asks the sound server, PulseAudio or PipeWire, for each program's sound on its
  own and adds them up. A program that it can't identify is left out.
- A window whose program is Null9, or started Null9, gets no sound. That can be the desktop.

| File | What is in it |
| --- | --- |
| `share_sound.h` | What the app calls |
| `windows.cc`, `linux.cc` | The recording |
| `mixer.cc` | Makes one even stream, 100 pieces a second, of what comes |
| `share_sound_test.cc` | The test, with real sound |

The app records with it for a share on its own connection, and the
[share part](../../share_part/README.md) for a stream that it sends. The share part leaves out
what the app plays, not only itself.

## Test

```sh
cmake -S . -B out && cmake --build out && out/share-sound-test
```

It plays three tones: one as another program, one as Null9 and one as a program that Null9
started. Only the first may be in what is recorded. "Share sound" runs it on GitHub.

GitHub's Windows machines have no speaker, so there it only checks what needs none, and
warns that nothing was recorded. After a change in `windows.cc` or `mixer.cc`, download
`share-sound-test` from that run and start it on a Windows computer. It plays quietly for
some seconds and ends with an error if anything of Null9 was recorded. On 27 December 2026
it passed on a GitHub machine that had a virtual sound card for that one day: nothing of
Null9 or its helper was in the recording.

## Limits

- A program that records the computer's sound and plays it again, such as Voicemeeter or
  EasyEffects, can bring the call into a share. Null9 can't tell that sound from the
  program's own.
