# Voices for type to talk

This lets each voice read the same twelve lines without a network, for
[#626](https://github.com/Sinoffate/null9/issues/626). It measures how long a line takes, and how
well it can be understood. Nothing here is part of the app.

## Results on Linux

Measured on 2026-12-30 on a virtual machine with four cores of a 2.1 GHz Intel Xeon. The downloaded
voices used two of them.

| Voice | First line | Ready after | Memory | Download | Words heard wrong, plain | Words heard wrong, chat |
| --- | --- | --- | --- | --- | --- | --- |
| eSpeak NG 1.51 | 0.04 s | 0.01 s | Under 40 MB | Installed by the person | 5% | 11% |
| Flite 2.2 | 0.07 s | 0.05 s | Under 40 MB | 3 MB | 0% | 11% |
| RHVoice 1.8.0 | 0.14 s | 0.14 s | Under 40 MB | Installed by the person | 0% | 5% |
| Kokoro 1.0 | 2.8 s | 1.2 s | 700 MB | 350 MB | 0% | 0% |
| Supertonic 3 | 1.5 s | 0.9 s | 315 MB | 129 MB | 0% | 3% |
| Pocket TTS | 2.2 s | 1.1 s | 640 MB | 98 MB | 2% | 14% |

- **Ready after** is the time until a line of 10 words is complete, once the voice is loaded.
  **First line** includes loading it. The [plan](https://github.com/Sinoffate/null9/pull/561) allows 2 seconds until the line is heard.
- **Words heard wrong** is what Whisper, which writes down speech, got wrong. The plain lines have
  61 words and the chat lines 37, with names of games, numbers and "brb". So one word is
  2 to 3%, and small differences mean nothing.

## Results on Windows

Measured on 2026-12-30 on GitHub's Windows Server 2025 machine, with four cores of an AMD EPYC 9V74.
The voices it had are David, Mark and Zira, all for American English.

| Voice | First line | Ready after | Memory | Words heard wrong, plain | Words heard wrong, chat |
| --- | --- | --- | --- | --- | --- |
| Voices of Windows | 1.2 s | 0.01 s | 72 MB | 0% | 0% |
| Kokoro 1.0 | 2.8 s | 1.2 s | 660 MB | 0% | 0% |
| Supertonic 3 | 1.6 s | 0.9 s | 310 MB | 0% | 3% |
| Pocket TTS | 1.4 s | 0.7 s | 640 MB | 2% | 11% |

## What they mean

- **Windows: use its own voices.** They are quick, Whisper understood every word, and nothing has to be
  downloaded or shipped.
- **Linux: ship Flite.** The project owner chose it on 2026-12-30, without a voice to download. It is 3 MB,
  starts at once and works on every system, but it sounds like a machine and only speaks English.
- **Kokoro was the best on Linux**, and the only one there that Whisper understood without a mistake. We
  suggested it as an extra download. If it comes back, it should load when someone opens the line to type, because loading
  takes longer than the 2 seconds, and leave the memory again after a while.
- **eSpeak NG can stay an extra** for people who have it and need another language. The app would start it
  as a program of its own, and never ship it. Ubuntu suggests its library with the desktop but not
  this program, so many people don't have it.
- **Supertonic 3** is smaller than Kokoro and speaks 31 languages, but its licence binds everyone
  who uses it to a list of rules. We would have to put those into our own terms.
- **Pocket TTS is out.** It put words such as "and" and "you" in front of lines, which nobody typed. It also
  copies any voice from a recording, which the [plan](https://github.com/Sinoffate/null9/pull/561) rules out.
- **Kokoro needs our own way from letters to sounds.** The usual one is eSpeak NG. `voicebench/phonemes.py`
  shows that word lists are enough for English: of the twelve lines, only "gg", "brb" and "Valorant" were not in them.
  Short unknown words are spelled out. A long made-up name would be too, which sounds odd.
  Other languages would need word lists of their own.
- **The 8-bit Kokoro is no way out.** Its download is 132 MB, but it took 3.4 seconds for the same line. That was tried
  once by hand, and this tool doesn't have it.

## Languages and licences

| Part | Languages here | Licence | Could it be part of the app? |
| --- | --- | --- | --- |
| Voices of Windows | Those that the person installed | Part of Windows | Not needed |
| eSpeak NG | Over 100 | GPL 3 or later | No. Only as a program that the person installed |
| Flite, with its voice "slt" | English | BSD-like, by Carnegie Mellon University | Yes. A few build scripts are under the GPL, and none of them ends up in the program |
| RHVoice | English, and nine more in Ubuntu | LGPL 2.1 or later, and parts of the build under the GPL. Each voice has its own licence, some without commercial use | No |
| Kokoro 1.0, model and voices | English here. The model knows 8 more | Apache 2.0 | Yes, but not the whole download. That also holds eSpeak NG's data, which is under the GPL |
| Misaki 0.9.4, only its word lists | English | Apache 2.0 | Yes. How the larger list was made is not written down, so `security-engineer` should look at it |
| Supertonic 3, model | 31 | OpenRAIL-M, with rules for use | Only with those rules in our terms |
| Pocket TTS, model | English here | CC BY 4.0. Each voice has its own licence | Not recommended |
| sherpa-onnx 2.0.4, runs the models | | Apache 2.0, with ONNX Runtime under MIT | Yes. Versions before 2.0 contain eSpeak NG, so never use those |
| Whisper small.en, only for this test | English | MIT | Not needed |

[Piper](https://github.com/OHF-Voice/piper1-gpl) was not tried, because it is under the GPL.

## No text leaves the device

- On Linux, each voice runs in a network of its own with nothing in it. On Windows, the firewall
  refuses every connection of the program that makes the speech. Windows itself stays connected there.
- Each run, also for a single line, first tries to reach the internet, and stops if it can.
- The text goes to an installed program through a pipe, because every user of the computer can read
  the command line of a program.

## Run it

You need Python 3.12 or newer. On Linux, install the voices you want to compare, such as
`espeak-ng`, `flite` or `rhvoice rhvoice-english`.

```sh
cd tests/voices
python3 -m venv .venv
.venv/bin/pip install --require-hashes -r requirements.txt
.venv/bin/python -m voicebench "Watch the door on the left" --voice kokoro
.venv/bin/python -m voicebench
```

The first form reads out one line, and the second compares all voices in about two minutes. Both
leave the sound in `samples/`. The first run downloads up to 1.2 GB and checks it against fixed
checksums. Without `--voice`, the first form uses every voice it finds.

On Linux, this needs `unshare --map-root-user --net`, which some systems refuse to ordinary users. On
Windows, it stops unless the firewall refuses connections. The "Voice trial" workflow does
that, and keeps the sound for 90 days.

The unit tests are `.venv/bin/python -m unittest`. To change a package, edit `requirements.in`, then
run `uv pip compile --generate-hashes --universal --python-version 3.12 requirements.in -o requirements.txt`.

## What the numbers leave out

- Whether a voice is pleasant. People have to listen to the samples for that.
- Languages other than English.
- A computer that runs a game at the same time.
- The way through a call, which adds the call's own delay.
