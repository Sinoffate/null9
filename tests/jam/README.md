# Jam trial

This finds out how little delay music needs to get from one home to another, for
[#650](https://github.com/Sinoffate/null9/issues/650). It decides whether
[jam mode](../../docs/plans/more-calls-and-streams.md#jam-mode) can be built. Nothing here is part of the
app.

## Result

**Two people can stay under 40 ms, but only with a sound path of our own, a good sound card and a cable.** Today's
sound engine can't get there, whatever we set. So the recommendation is jam mode for two people first, with
the conditions below. 40 ms is about where
[musicians in a study](https://www.mdpi.com/1999-5903/17/8/337) stopped staying together.

| Between two homes, 15 ms apart one way | Without a sound card | With one |
| --- | --- | --- |
| Calls as they are today, through a server in a home | 148 ms | More than 150 ms |
| Today's engine with every change at once | 81 ms | About 90 ms |
| **A sound path of our own** | **26 ms** | **About 34 to 42 ms** |

The first column is measured. The second is a sum: a real sound card and its cables add 8.8 ms (MOTU M2) to
12.4 ms (first Scarlett 2i4) in
[one person's measurements](https://forum.loopypro.com/discussion/58564/comparing-interface-latency) with blocks of 64 samples, and
[16 ms](https://discourse.ardour.org/t/typical-latency-with-usb-interfaces/104145) for another old one with blocks of 128.

### Each change alone, with today's engine

Middle of three runs, each with 28 seconds of sound. No call had a gap.

| Change | Delay | From run to run | Music score |
| --- | --- | --- | --- |
| None: calls as they are today | 148 ms | 140 to 152 ms | 3.77 |
| 10 ms packets | 136 ms | 133 to 141 ms | 3.79 |
| Direct connection | 124 ms | 123 to 132 ms | 3.78 |
| No waiting for late packets | 145 ms | 143 to 146 ms | 3.78 |
| Smallest sound buffers | 131 ms | 118 to 132 ms | 3.79 |
| No echo or noise removal | 158 ms | 158 to 159 ms | 4.45 |
| **All of them** | **81 ms** | 71 to 84 ms | 4.37 |

- **Asking it not to wait does almost nothing.** Its buffer for late packets still held 23 to 33 ms in the runs with
  everything on. The engine decides that itself.
- **No cleaning alone was slower,** because Chromium then handled sound in larger blocks (512 samples in place of 256),
  and its buffer held 60 ms. Together with small buffers that does not happen.
- **Cleaning harms music.** The score is [ViSQOL's](https://github.com/google/visqol), up to about 4.7. That difference is
  worth having even without jam mode.

### A sound path of our own

It takes sound from the system, packs 2.5 ms at a time with Opus at a constant 256 kbit/s in stereo, seals each packet,
and sends it over a direct WebRTC data channel, which is encrypted as well. The other side waits a fixed time and plays.

| Block of the sound system | Waits for late packets | Delay | Gaps a minute | Sound filled in | Blocks left out |
| --- | --- | --- | --- | --- | --- |
| 128 samples | 3 ms | 23.9 ms | 427 | 2.31% | 5 |
| 128 samples | 4 ms | 24.7 ms | 4 | 0.02% | 0 |
| **128 samples** | **5 ms** | **25.7 ms** | **6** | **0.04%** | **1** |
| 64 samples | 3 ms | 23.6 ms | 18 | 0.09% | 44 |
| 64 samples | 5 ms | 25.5 ms | 0 | 0% | 29 |

Middle of three runs for the delay, which differed by 0.2 ms at most. Gaps and blocks are from all three, 85 seconds together.

- **Ten minutes at the setting in bold** had 34 gaps, about 3 a minute and 0.02% of the sound, and stayed at 25.9 ms. Most gaps
  are one packet long, which is 2.5 ms, and Opus fills them in. Nobody has listened to how that sounds.
- **The machine itself left out 28 blocks** in those ten minutes, because it was too slow for a moment. That adds about 3 short
  gaps a minute. A computer at home that isn't shared with other people may do better.
- **Smaller blocks save time only in the sound card.** The test machine couldn't keep up with them.

**What is left at 25.7 ms:**

| Part | Time | Can it shrink? |
| --- | --- | --- |
| The way between the homes | 15 ms | No. See below |
| Waiting for late packets | 5 ms | Only on a steadier network |
| Filling a packet | 2.5 ms | It is Opus's shortest |
| What Opus looks ahead | 2.5 ms | No |
| Splitting sound into blocks, sealing, sending, playing | 0.7 ms | Hardly |

A block of 2.7 ms is taken off, because the test's own recorder adds it. It counts again as part of the sound card.

### When the network is worse

| Network | Waits | Delay | Gaps a minute | Sound filled in |
| --- | --- | --- | --- | --- |
| Packets up to 5 ms late | 5 ms | 26.4 ms | 203 | 0.87% |
| Packets up to 5 ms late | 8 ms | 29.3 ms | 0 | 0% |
| Packets up to 10 ms late | 8 ms | 30.0 ms | 1693 | 8.53% |
| Packets up to 10 ms late | 13 ms | 35.0 ms | 0 | 0% |
| 1 of 100 packets lost | 5 ms | 25.7 ms | 212 | 0.88% |
| 1 of 100 packets lost | 13 ms | 33.7 ms | 216 | 0.91% |

Two runs each. The wait has to be about 3 ms longer than packets come late. So a network where they come 10 ms late, as Wi-Fi may do, uses up
all the room that is left for the sound card. **Waiting longer doesn't bring back lost packets,** because nothing is sent twice.

### Shorter packets and sound

One run each, waiting 10 ms so that no packet is late.

| Packet | Bitrate | On the wire for one player, with replies | Delay against the first row | Music score |
| --- | --- | --- | --- | --- |
| 2.5 ms | 256 kbit/s | About 770 kbit/s | None | 4.71 |
| 2.5 ms | 128 kbit/s | About 640 kbit/s | None | 4.26 |
| 5 ms | 256 kbit/s | About 510 kbit/s | 2.4 ms more | 4.72 |
| 5 ms | 128 kbit/s | About 380 kbit/s | 2.3 ms more | 4.35 |
| 10 ms | 128 kbit/s | About 260 kbit/s | 7.6 ms more | 4.39 |

So short packets cost bandwidth, not sound, as long as the bitrate is 256 kbit/s. Two and a half milliseconds more
save a third of it.

## What it asks from people

- **At most about 15 ms from one home to the other,** which is a ping of 30 ms. In the
  [FCC's report of 2023](https://data.fcc.gov/download/measuring-broadband-america/2023/2023-Fixed-Measuring-Broadband-America-Report.pdf), a ping from a home
  to a nearby test server took 8 to 14 ms on fiber, 13 to 22 ms on cable and 20 to 61 ms on DSL. Two homes that
  meet in the same place are half the sum of theirs apart: 8 to 14 ms one way with two fiber lines, 13 to 22 with two cable
  ones. So fiber fits, cable often does, and DSL seldom.
- **A sound card with short buffers.** Windows gives programs
  [10 ms buffers by default](https://learn.microsoft.com/en-us/windows-hardware/drivers/audio/low-latency-audio), and less only if the
  driver offers it. Microsoft's own driver goes down to 128 samples. With 10 ms buffers, jam mode can't stay under 40 ms.
- **A cable** in place of Wi-Fi, and headphones, because nothing removes an echo.

So the app has to measure the delay and show it before two people start, as the plan says.

## What this doesn't tell

- **No real sound card, home network or musician was part of it.** Everything ran on one Linux machine with four processor
  cores, a made-up sound card and a made-up network, which delays each packet by 15 ms and up to 2 ms more, evenly spread.
  That spread is our guess for two homes on a cable.
- **Two real sound cards never run at exactly the same speed.** Jam mode has to even that out, which the trial doesn't.
  It may cost a little delay.
- **Sound went one way only,** and Windows wasn't tried.
- **Today's engine was tried in Chromium,** as in the [media tests](../media/README.md). The app has the same engine,
  but its own sound buffers.
- **The sealing only stands in for the real one.** It uses AES-GCM from OpenSSL with a key for each run, so that its time is
  counted. The real design would use the media keys of a call, and needs `security-engineer`.

**The next step before building** is one evening with two real homes and two real sound cards, to check the sum in the first
table. [A program of its own](homes/README.md) is for that. It sends sound both ways and evens out the clocks of the two cards.

## Set up

You need Linux on x86-64, root (the sound has to go before other programs), and the [media tests](../media/README.md)
set up. On Ubuntu 24.04:

```sh
sudo apt-get install g++ cmake ninja-build pkg-config libjack-jackd2-dev libopus-dev libssl-dev \
  pipewire pipewire-pulse pipewire-bin pipewire-jack wireplumber pulseaudio-utils dbus
cd tests/jam
cmake -G Ninja -B build . && cmake --build build
export PYTHONPATH=../media
```

The build downloads [libdatachannel](https://github.com/paullouisageneau/libdatachannel) at a fixed commit.

## Run

Close other heavy programs first. Each line prints a table at its end, and `--out` keeps every run.

```sh
../media/.venv/bin/python -m jamtrial engine    # Today's engine, 20 minutes.
../media/.venv/bin/python -m jamtrial own       # A path of our own, 15 minutes.
../media/.venv/bin/python -m jamtrial long --rounds 1  # Ten minutes at the best setting.
../media/.venv/bin/python -m jamtrial networks  # Worse networks, 15 minutes.
../media/.venv/bin/python -m jamtrial sound --rounds 1 # Packet sizes and bitrates, 4 minutes.
```

The unit tests need neither root nor the build: `../media/.venv/bin/python -m unittest`

## How it measures

- `jam.cpp` holds what must keep exact time: the recorder, the network, and the two players of our own path.
- **One clock:** the recorder plays into the made-up microphone and hears the made-up speaker, so both are recorded
  together. Without a call in between, the same path takes exactly one block, which is taken off every result.
- **The delay** is found once a second by matching the two recordings, and each run counts with its middle value.
- **Three rounds,** each with the network 0.9 ms slower, so that the two players' blocks meet at different points. That
  is taken off too.
- **All sound goes through the made-up network,** or the run stops. The call through a server crosses it twice, because
  a server at someone's home is one more home away.
- **Encryption and constant size are checked in every run.** A packet that isn't sealed, or of another size, stops it.
- **Gaps** are counted by the player: sound that had to be filled in because its packet wasn't there in time.
