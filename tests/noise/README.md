# Noise suppression comparison

This compares ways to keep keyboards, fans and dogs out of a call, for
[#75](https://github.com/Sinoffate/null9/issues/75). It feeds the same noisy voices to
each suppressor, 10 ms at a time as in a call, and measures the result. Everything runs
on this machine. Nothing here is part of the app,
which now uses the low-delay DeepFilterNet3 on Windows and Linux
([how](#in-the-app)).

## Results

Measured on 2026-12-26 on one core of a 2.1 GHz Intel Xeon virtual machine.

| Suppressor | Added delay | Part of one core | Keyboard | Vacuum cleaner | Dog |
| --- | --- | --- | --- | --- | --- |
| Built in, at its "high" level | 7 ms | 0.2% | 7 dB | 12 dB | 5 dB |
| RNNoise | 20 ms | 7% | 29 dB | 32 dB | 24 dB |
| DPDFNet-2, 48 kHz | 50 ms | 25% | 32 dB | 36 dB | 23 dB |
| DeepFilterNet3 | 30 ms | 16% | 31 dB | 34 dB | 15 dB |
| DeepFilterNet3, low delay | 10 ms | 32% | 28 dB | 31 dB | 21 dB |

The last three columns say how much quieter the noise became between words. 10 dB
sounds about half as loud, and 30 dB about an eighth.

What a listening panel would probably say, from 1 to 5, by DNSMOS. The voice is 15 dB or
5 dB louder than the noise.

| Suppressor | Voice, 15 dB | Background, 15 dB | Overall, 15 dB | Voice, 5 dB | Background, 5 dB | Overall, 5 dB |
| --- | --- | --- | --- | --- | --- | --- |
| None | 3.61 | 3.27 | 2.91 | 3.32 | 2.59 | 2.46 |
| Built in | 3.50 | 3.51 | 2.95 | 3.41 | 2.86 | 2.57 |
| RNNoise | 3.59 | 4.18 | 3.37 | 3.49 | 4.09 | 3.24 |
| DPDFNet-2 | 3.65 | 4.19 | 3.44 | 3.61 | 4.18 | 3.39 |
| DeepFilterNet3 | 3.61 | 4.17 | 3.39 | 3.57 | 4.16 | 3.34 |
| DeepFilterNet3, low delay | 3.63 | 4.16 | 3.40 | 3.57 | 4.13 | 3.33 |

What each does to a voice with no noise to remove. "Clean speech" is ViSQOL's score,
where 4.73 means untouched. "Lost" is the part of the sound that came out over 10 dB too
quiet.

| Suppressor | Clean speech | Speech lost | Whisper lost | Laughter lost |
| --- | --- | --- | --- | --- |
| Built in | 4.17 | 0% | 0% | 0% |
| RNNoise | 4.23 | 0% | 37% | 27% |
| DPDFNet-2 | 4.66 | 0% | 34% | 14% |
| DeepFilterNet3 | 4.63 | 0% | 7% | 27% |
| DeepFilterNet3, low delay | 4.65 | 0% | 1% | 1% |

## What they mean

- **The built-in suppressor does little against keyboards and dogs**, 5 to 7 dB. It is made
  for steady noise. The app already has it, and the call library turns it on by default.
- **The low-delay DeepFilterNet3 is the best fit.** It removes within
  5 dB of the best for each noise, is the only strong one that keeps whispers and
  laughter, and adds 10 ms. The
  [step 2 plan](../../docs/plans/step-2-voice-proof.md) leaves about 37 ms for the
  microphone, the speaker and this. Turning off the built-in one gives back 7 ms.
- **Its price is processor use**, five times that of RNNoise. Phones have not been
  measured. The built-in one can stay in use wherever it is too heavy.

## In the app

`app/packages/voice_cleaner/` runs the model on Windows and Linux. Phones keep the built-in
suppressor until someone has measured them.

- `flutter_webrtc` 1.8.0 shares its native object, so no WebRTC build of our own is needed.
  Its `SetCapturePostProcessing` hands us 10 ms at a time, after echo removal and before
  muting, encoding and encryption.
- WebRTC's own suppressor is off while ours runs, so that sound is not cleaned twice. It
  takes over if ours cannot start, is too slow, or the microphone does not run at 48 kHz.
- When ours is off, sound passes through it unchanged. Setting the hook to nothing after a
  call has started would crash, because the library uses it without checking.
- The model takes about a second to load. Sound is not cleaned until then.

Measured on 2026-12-26 in encrypted calls between two copies on one Linux machine, with the
processor above and made-up devices:

| | Result |
| --- | --- |
| Added delay | 10 ms |
| App size | From 24 to 70 MB as a download, from 58 to 127 MB installed |
| Work for each 10 ms of sound, median | 2.1 ms |
| The same, slowest 1% | 3.1 ms |
| Slowest piece in a call | 5 to 13 ms |

- That leaves about 27 ms of the delay target for a real microphone and speaker.
- A slow piece can arrive late, and the listener's side then waits up to 20 ms more for about
  15 seconds. This also happens without the model on a busy machine.
- It has been built for Windows but not used in a call there. Real microphones have not been
  measured.

## Licences

| Part | Version | Licence | Used for |
| --- | --- | --- | --- |
| DeepFilterNet, code and models | 0.5.6 | MIT or Apache 2.0 | Candidate |
| RNNoise, from `pyrnnoise` | 0.4.6 | BSD 3-Clause, wrapper Apache 2.0 | Candidate |
| DPDFNet, code and models | 0.6.0 | Apache 2.0 | Candidate |
| WebRTC, from `aec-audio-processing` | 1.0.1 | BSD 3-Clause | Built-in suppressor |
| DNSMOS model | commit `785ab12` | Code MIT, other content CC BY 4.0 | Scoring |
| ViSQOL, from `visqol-python` | 3.8.0 | Apache 2.0 | Scoring |
| EARS voices | First release | CC BY-NC 4.0 | Test sounds |
| ESC-50 noises | commit `33c8ce9` | These six recordings: CC0. The collection: CC BY-NC 3.0 | Test sounds |

The test sounds may not be used commercially. They are downloaded when the test runs, and
must not be added to the repo or the app.

Not compared: Krisp and similar paid or closed products, anything that sends sound to a
service, and models that work at 16 kHz, because they would remove the top of the voice.

## Run it

You need Linux on x86-64, Python 3.12 or newer and a C++ compiler.

```sh
cd tests/noise
python3 -m venv .venv
.venv/bin/pip install --no-deps --require-hashes -r requirements-engines.txt
.venv/bin/python -m noisebench --save sounds
```

It takes four to seven minutes on 4 cores, and leaves every result in `sounds/` to listen
to. The first run downloads about 100 MB and checks it against fixed checksums. `--only`
picks suppressors. Installing builds `aec-audio-processing` from source, which fetches
build tools whose versions are not pinned, so do it in a container or a spare machine.

The unit tests need only `requirements.txt`:

```sh
.venv/bin/python -m unittest
```

To change a package, edit the `.in` file, then run
`uv pip compile --generate-hashes --universal --python-version 3.12 NAME.in -o NAME.txt`.
For `requirements-engines`, add `--excludes excludes.txt`. It leaves out `matplotlib`, which
`pyrnnoise` asks for but only its command line uses, and with it Pillow. `--no-deps` above
stops pip from asking for it again. The list already names everything else.

## How it measures

- **Sounds:** four people from EARS each read for up to nine seconds, mixed with six noises (two of
  each kind) at two levels. They also whisper and laugh with no noise.
- **Delay:** how late the voice comes out, by matching it against what went in.
- **Fresh start:** each suppressor starts anew for each recording. It hears one second of
  noise before the person speaks, and that second is not scored.
- **Processor use:** time taken divided by the length of the sound, from the fastest of three
  runs with nothing else running.
- **Built in:** the packaged WebRTC is an older copy that lets us pick the "high" level a call uses.
  LiveKit 1.4.0's Python kit has a current copy, fixed at "moderate". At that level the two agreed on
  delay, and on noise removed to within 0.2 dB, in two checks.

## What the numbers leave out

- Real microphones, rooms, echo, and other people talking near the microphone, which these
  suppressors are not made to remove.
- Windows and Android, and the slowest single 10 ms block, which decides if sound stutters.
- The candidates may have been trained on some of these public recordings, which would
  flatter them.
