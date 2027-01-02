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

## Load test

This fills one call and measures what the LiveKit server needs: 24 people who receive
everything, 5 who talk, and 4 video streams of about 6.6 Mbps together in place of one
screen share. It needs only the Python packages above, and downloads LiveKit's own
command-line tool to play the people.

```sh
.venv/bin/python -m callbench.load
```

It runs for 10 minutes, with the server on the first two processor cores and the people
on the others, so the machine needs at least four. It ends with status 1 if a target is
missed. Memory growth is only judged with `--minutes 70`: ten minutes to settle, then an
hour. The "Load test" workflow on GitHub does that when someone starts it by hand.

A result that counts needs a second machine to play the people. On the server's machine,
give the address that the other one can reach it at:

```sh
.venv/bin/python -m callbench.load --listen 192.0.2.7
```

It prints the command to run on the other machine, with keys made for that one test. That
machine shows how many packets each person lost. The server listens on ports 7880 and 6789
(TCP), 7881 (TCP), and 7882 and 3478 (UDP) while the test runs, so use a network you trust.

`--shares 4` has four screen shares in place of one. `--small-shares 14` adds 14 more at about
1.6 Mbps each, a little more than a stream's small size. `--listeners 15` changes how many
people receive all of it. Nobody can receive more than 25 of the tool's videos.

On 2027-01-01, for one minute each, with LiveKit 1.14.1 on two cores of a virtual machine:

| People who watch | Each receives | Processor | Memory | Sent |
| --- | --- | --- | --- | --- |
| 24 | 1 share | 14% | 188 MB | 161 Mbps |
| 15 | 4 shares | 23% | 240 MB | 414 Mbps |
| 15 | 1 share and 14 small ones | 25% | 262 MB | 472 Mbps |
| 15 | 6 shares | 31% | 297 MB | 633 Mbps |
| 24 | 6 shares | 50% | 452 MB | 1,067 Mbps |

So two cores carry about 1 Gbps within the target, whatever it is made of, and the upload of the
machine is the limit before that.

With `--cameras 10`, ten people have a camera on, in place of the screen share. Each camera goes out
in three sizes, and everyone asks for the size of a small tile.

The load test does not cover three things. The people send voice at about 20 kbps instead
of 96, in just as many packets. Their media is not end-to-end encrypted, because the tool
cannot do that. The server never decrypts media, so this should cost it nothing extra. And
everyone receives everything, with no bad connections.

## How the delay and quality tests measure

- **Setup:** 24 calls for each network, 12 at a time, each with one person talking and
  one listening. Voice is Opus at 96 kbps mono in 20 ms packets.
- **Network:** a relay between the browser and the server adds 30 ms to each round
  trip. The loss you ask for is the total between talker and listener, split evenly
  over both halves of the trip.
- **Packets sent again:** the relay compares each one with its first copy. If the encrypted
  contents differ, the run stops with an error.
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
