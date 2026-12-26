# Delay and quality tests

These tests hold real calls through the LiveKit version that Null9 ships and
measure what a listener hears. Chromium stands in for the app, because both use
the same WebRTC engine. Calls are end-to-end encrypted unless you turn that off.

## Set up

You need Linux on x86-64 or 64-bit ARM, Python 3.12 or newer, Node.js and FFmpeg
with Opus. The first run also downloads the LiveKit server and the test sounds, and
checks both against fixed checksums.

```sh
cd tests/media
python3 -m venv .venv
.venv/bin/pip install --require-hashes -r requirements.txt
.venv/bin/playwright install chromium
npm ci
```

To use a Chromium that you already have, put its path in `CHROMIUM` and skip the
`playwright install` step.

## Run

```sh
.venv/bin/python -m callbench
```

It takes about two minutes on 4 cores. Close other heavy programs first, and stop any
LiveKit server on the same machine. The command ends with status 1 if a target in the
[step 2 plan](../../docs/plans/step-2-voice-proof.md) is missed. `--help` lists the
options for packet loss, jitter, bitrate, stereo, constant bitrate, silence detection,
speech with pauses, and music.

To change a Python package, edit `requirements.in`, then run
`uv pip compile --generate-hashes --universal --python-version 3.12 requirements.in -o requirements.txt`.

The unit tests need neither a browser nor a server:

```sh
.venv/bin/python -m unittest
```

## How it measures

- **Setup:** 24 calls for each network, 12 at a time, each with one person talking and
  one listening. Voice is Opus at 96 kbps mono in 20 ms packets.
- **Network:** a relay between the browser and the server adds 30 ms to each round
  trip. The loss you ask for is the total between talker and listener, split evenly
  over both halves of the trip.
- **Delay:** both people share one clock, and the received sound is matched against the
  sent sound once a second.
- **Quality:** ViSQOL compares the call with the original clip. The same clip through
  Opus alone shows the best score possible at that bitrate.
- **Gaps:** the longest stretch in any call where sound was sent and almost none was
  heard.

## What the numbers leave out

- **Microphones and speakers.** The delay has no audio hardware in it, so a real call is
  slower. The test's own recording path adds the amount shown beside the result.
- **The app.** Flutter's audio settings can differ from Chromium's.
- **More than one voice.** ViSQOL's one freely licensed speech clip is used three times
  in a row.

## Baseline

Measured on 2026-12-26 with LiveKit 1.14.1 on a 4-core virtual machine that ran the
server and the browsers together. Each row is one run of 24 calls.

| Packet loss | Median delay | 95% delay | Opus alone | Call | Longest gap |
| --- | --- | --- | --- | --- | --- |
| 0% | 101 ms | 118 ms | 4.52 | 4.49 | None |
| 0% | 102 ms | 109 ms | 4.52 | 4.48 | None |
| 0% | 102 ms | 116 ms | 4.52 | 4.51 | None |
| 5% | 100 ms | 166 ms | 4.52 | 4.24 | 80 ms |
| 5% | 103 ms | 182 ms | 4.52 | 4.22 | 90 ms |
| 5% | 104 ms | 197 ms | 4.52 | 4.23 | 80 ms |

The median and the quality scores repeat well. The 95% delay does not: it depends on
the one or two slowest of the 24 calls, and moved by 9 ms without loss and 31 ms with
it. Do not read a small change in it as a real one.
