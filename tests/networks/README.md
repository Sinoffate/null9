# Changing networks in a call

This measures what is lost when a device moves from Wi-Fi to mobile data or back in a call, for
[#953](https://github.com/Sinoffate/null9/issues/953). Nothing here is part of the app.

## Result

Measured on 2027-01-01 with the app as it was on that day. No call ended, the security code of each call
stayed the same, and nobody else ever saw the person leave.

But sound is gone for 2 to 10 seconds, in one direction or the other. The goal is at most 1 second in nine
of ten moves. **Connecting again at once is not enough for that on the way to mobile data:** what the
person says is still missing for about 4 seconds.

### Both networks are there

The Wi-Fi goes away while mobile data already works, or comes back before mobile data is switched off.
Each cell is the middle of five moves, and the longest.

| | Others hear them | They hear others | A stream they watch |
| --- | --- | --- | --- |
| **Computer, today** | | | |
| To mobile data | 2.0 s, 2.2 s | 7.0 s, 7.2 s | 5.8 s, 6.6 s |
| To Wi-Fi | 0.7 s, 0.9 s | 6.0 s, 6.1 s | 7.2 s, 7.5 s |
| **Computer, connecting again at once** | | | |
| To mobile data | 3.6 s, 4.2 s | 0.6 s, 0.7 s | 1.4 s, 1.5 s |
| To Wi-Fi | 0.7 s, 1.8 s | 1.4 s, 1.9 s | 2.1 s, 4.1 s |
| **Phone, today** | | | |
| To mobile data | 3.7 s, 4.2 s | 0.5 s, 1.3 s | 0.9 s, or never |
| To Wi-Fi | Under 0.6 s, 0.9 s | 10.5 s, 10.8 s | 12 s, or never |
| **Phone, connecting again at once** | | | |
| To mobile data | 3.7 s, 4.1 s | 0 s, 0.7 s | 1.0 s, 1.1 s |
| To Wi-Fi | 0.8 s, 1.2 s | 0.8 s, 0.9 s | 1.2 s, 18 s |

"Never" is a fault of its own, [#1031](https://github.com/Sinoffate/null9/issues/1031): a stream that is
watched from outside the call stays dark once its connection had to be rebuilt. That happened in 4 of 5 runs
with the phone, at the first or second move, and never to the computer.

### After 5 seconds without any network

The time from the moment the new network worked. The goal of 5 seconds is already met for voice.

| | Others hear them | They hear others | A stream they watch |
| --- | --- | --- | --- |
| **Computer, today** | | | |
| To mobile data | 1.7 s, 2.6 s | 1.8 s, 2.9 s | 1.8 s, 9.5 s |
| To Wi-Fi | 0.1 s, 1.7 s | 1.4 s, 1.8 s | 1.6 s, 2.3 s |
| **Computer, connecting again at once** | | | |
| To mobile data | 2.0 s, 2.3 s | 1.8 s, 1.8 s | 2.1 s, 20 s |
| To Wi-Fi | 0.1 s, 0.2 s | 0.7 s, 0.8 s | 0.8 s, 3.1 s |
| **Phone, today** | | | |
| To mobile data | 1.7 s, 1.8 s | 0.4 s, 0.7 s | 1.3 s, 2.9 s |
| To Wi-Fi | 1.0 s, 4.2 s | 0.8 s, 0.9 s | 0.9 s, 20 s |
| **Phone, connecting again at once** | | | |
| To mobile data | 2.4 s, 2.7 s | 0 s, 0 s | 0 s, 1.5 s |
| To Wi-Fi | 1.8 s, 1.9 s | 0 s, 0 s | 0 s, 0.1 s |

On the phone, what others hear counts from the moment Android named the new network. Once, 20 seconds
after a move, others lost 0.7 seconds more.

### Whispers and other ways to lose the Wi-Fi

- **A whisper** takes as long as the voice in a call. To mobile data: 1.6 s on the computer, 2.5 s at most,
  and 3.8 s on the phone, 4.2 s at most. To Wi-Fi: 0.8 s on the computer, 2.4 s at most, and 0.8 s at most
  on the phone.
- **Walking away from the Wi-Fi.** The Wi-Fi still shows, but nothing comes through for 5 seconds before
  it is gone. On the computer, sound was back 2.4 s after it was gone, 2.7 s at most, in both directions.
  On the phone they heard others again within 0.3 s of that, and others heard them after 1.3 to 2.2 s. Coming
  home after such a walk took the phone longer, up to 15 s until they heard others.
- **Coming home.** Mobile data stayed for 20 seconds after the Wi-Fi was back. The gap is the same as
  without that, so waiting does not help: it comes only once the old network goes.
- **Messages** take longest. Their connection notices a dead network only when a ping stays without an
  answer, which is asked every 25 seconds. They were often still gone 25 seconds after a move.

### What this means for building it

- **Connecting again at once helps what the person hears,** most of all on a phone that comes home: from 10.5
  to 0.8 seconds. It helps a stream as much.
- **It does not help what others hear on the way to mobile data.** There, about 3.5 seconds pass before the
  new way is used to send. The cause has to be found first.
- **After a moment without any network it changes little,** and what others hear came back a little later with it.
  So it is not needed there.
- **Linux does not tell the app about a move,** as long as some network is there. The library that the app
  asks, `connectivity_plus`, looks only at whether there is a connection, by what we read in its code. The
  computer here was told by this test. So on Linux the app has to notice it some other way, such as by
  missing sound.
- **The notice after half a second** in the drawings for this fits. Some gaps are shorter, and then nothing
  shows.

### What the numbers leave out

- **Real networks and phones.** The computer is a Linux one with two made-up networks, with 5 ms one way over
  Wi-Fi and 25 ms over mobile data. The phone is Google's emulator with Android 15. Both of its networks lead
  through the same computer, and its radio is never slow to wake up.
- **Windows.** Nobody has tried it.
- **Gaps under 0.4 seconds.** Speech itself has such pauses. What others hear from the phone is known only
  to about 0.4 seconds, and gaps under 0.6 seconds don't count. Its microphone was silent, and then the
  app sends something only every 0.4 seconds.
- **Few moves:** five for each cell, three for walking away and for coming home.

## Trying it with a real phone

This needs a test version of Null9, a server that can be reached from outside the home, and a second person,
or a second device in another room.

1. Join a voice channel on both. Turn on mobile data and Wi-Fi on the phone.
2. Have the second person count aloud, one number a second, and count along on the phone.
3. Switch the Wi-Fi off in the phone's quick settings. Write down which numbers each side missed.
4. Wait for a minute, switch the Wi-Fi on again, and write down the same.
5. Do both five times.
6. Do it once more by walking out of reach of the Wi-Fi and back. Nobody can measure that one here.
7. Do steps 3 and 4 again while the phone watches a stream, and look at how long the picture stands still.

Put the numbers on [#953](https://github.com/Sinoffate/null9/issues/953), with the kind of phone, but without
the address of the server.

## How it works

`app/integration_test/network_moves.dart` runs twice. One stays, talks, listens and streams. The other joins
it, watches the stream from another channel and is moved. Each says what it has decoded, all the time, and
`moves.py` looks for gaps in that.

- `systems.py` moves a **computer**: a network of its own for the Null9 server, LiveKit with the settings of
  `deploy/livekit.yaml`, and two ways to them. Or a **phone** over `adb`, which switches its own Wi-Fi and
  mobile data.
- `gaps.py` works out the gaps. `tunnel.py` gives the servers an encrypted address, because the app refuses
  any other.

## Run it

It needs Linux, root, `iproute2`, `openssl`, `xvfb`, PulseAudio, and a PostgreSQL server. First set up
[tests/media](../media/README.md). Then build both programs:

```sh
(cd server && cargo build --locked)
(cd app && flutter build linux --release -t integration_test/network_moves.dart)
# For the phone. An emulator on a computer needs android-x64.
(cd app && flutter build apk --release --target-platform android-x64 -t integration_test/network_moves.dart)
```

Then, as root, with `XDG_RUNTIME_DIR` naming where PulseAudio runs for root, `DATABASE_URL` naming an empty
database, and no proxy set:

```sh
cd tests/networks
PYTHONPATH=../media ../media/.venv/bin/python moves.py --moves 5 \
  ../../app/build/linux/x64/release/bundle/null9 ../../server/target/debug/null9-server
```

| Option | What it does |
| --- | --- |
| `--pause 5` | No network at all for 5 seconds |
| `--at-once` | Connect again as soon as the system names the new network |
| `--whispers` | Whisper to another channel in place of talking |
| `--fade 5` | The Wi-Fi loses everything for 5 seconds before it goes |
| `--linger 20` | Mobile data stays for 20 seconds once the Wi-Fi is back |
| `--untold` | The system doesn't tell the app about the move |
| `--no-delay` | For a kernel without `sch_netem` |
| `--phone ADDRESS` | Move the phone that `adb` sees. It reaches this computer at that address |

Use an emulator for `--phone`, with the test app installed and no other Null9 on it: the test runs
`adb root`, changes firewall rules, and ends the app. Use a new database each time.
