# Changing networks in a call

This measures what is lost when a device moves from Wi-Fi to mobile data or back in a call, for
[#953](https://github.com/Sinoffate/null9/issues/953). Nothing here is part of the app.

## Result

Measured on 2027-01-01, first with the app as it was, then with what was built for it. No call ended, the
security code of each call stayed the same, and nobody else ever saw the person leave.

The goal is at most 1 second without sound in nine of ten moves, in both directions.

- **A phone meets it.** In 40 moves, they heard others again within 1 second each time, and others heard
  them within 1 second in 37. The other three took 1.2 to 1.3 seconds.
- **A computer doesn't yet.** What others hear on the way to mobile data is gone for 3.4 seconds, which is
  longer than before. What the person hears comes back after 1 to 2 seconds in place of 7.

### Both networks are there

The Wi-Fi goes away while mobile data already works, or comes back before mobile data is switched off.
Each cell is the middle and the longest: of 20 moves for the phone now, 6 for the computer now, and 5 for
what was before.

| | Others hear them | They hear others | A stream they watch |
| --- | --- | --- | --- |
| **Phone, before** | | | |
| To mobile data | 3.7 s, 4.2 s | 0.5 s, 1.3 s | 0.9 s, or never |
| To Wi-Fi | Under 0.6 s, 0.9 s | 10.5 s, 10.8 s | 12 s, or never |
| **Phone, now** | | | |
| To mobile data | 0.8 s, 0.9 s | 0.4 s, 0.7 s | 1.0 s, 1.6 s |
| To Wi-Fi | 0.7 s, 1.3 s | 0.7 s, 0.9 s | 0.9 s, 1.7 s |
| **Computer, before** | | | |
| To mobile data | 2.0 s, 2.2 s | 7.0 s, 7.2 s | 5.8 s, 6.6 s |
| To Wi-Fi | 0.7 s, 0.9 s | 6.0 s, 6.1 s | 7.2 s, 7.5 s |
| **Computer, now** | | | |
| To mobile data | 3.4 s, 4.1 s | 0.9 s, 1.0 s | 1.7 s, 1.9 s |
| To Wi-Fi | 1.2 s, 1.7 s | 1.7 s, 1.8 s | 1.9 s, 2.6 s |

"Never" was a fault of its own, [#1031](https://github.com/Sinoffate/null9/issues/1031), and is fixed.

### After 5 seconds without any network

The time from the moment the new network worked, on the phone, in four moves each way. The goal of 5 seconds
was met before, and still is.

| | Others hear them | They hear others | A stream they watch |
| --- | --- | --- | --- |
| To mobile data | 0.2 s, 2.6 s | 0.4 s, 1.2 s | 0.5 s, 0.6 s |
| To Wi-Fi | 0.7 s, 1.1 s | 0.7 s, 0.8 s | 0.7 s, 1.8 s |

### Whispers and walking away, on the phone

- **A whisper** was gone for 0.8 s on the way to mobile data, 1.3 s at most, and for 0.4 s to Wi-Fi, 1.7 s at
  most.
- **Walking away from the Wi-Fi.** The Wi-Fi still shows, but nothing comes through for 3 seconds before it
  is gone. Sound was back within 0.9 s of that for them, and 1.3 s for others. Once in six times, a stream
  took 3.8 s. Nothing helps against the 3 seconds before, because the system still names the Wi-Fi.
- **Messages** were back after 0.1 to 1.2 s. Before, that often took more than 25 seconds.

### Why it took so long

- **WebRTC likes Wi-Fi better than mobile data.** It went on sending over the dead Wi-Fi for 3.5 seconds.
  On Android the app now names the network that the phone uses, and has WebRTC give up a dead way after half a
  second, for 10 seconds after each move. Windows and Linux need a change in our own build of WebRTC for this.
- **A phone without any network for some milliseconds.** The kit tried once to resume the call in that moment,
  and then built it again, which takes 3 seconds. That was 3 of 10 moves. The app now goes on trying.
- **Connections wait for an answer** before they see that a network is gone. Now each one goes over as soon
  as the system names another network.
- **Linux does not say so** while some network is there. `connectivity_plus` looks only at whether there is a
  connection. So in a call the app looks at the list of networks itself, twice a second.

### What the numbers leave out

- **Real networks and phones.** The computer is a Linux one with two made-up networks, with 5 ms one way over
  Wi-Fi and 25 ms over mobile data. The phone is Google's emulator with Android 15. Both of its networks lead
  through the same computer, and its radio is never slow to wake up.
- **Windows.** Nobody has tried it.
- **From one Wi-Fi to another.** Android and Windows say nothing of that, so there the old way has to fail
  first, as before.
- **Gaps under 0.4 seconds.** Speech itself has such pauses. What others hear from the phone is known only
  to about 0.4 seconds, and gaps under 0.6 seconds don't count. Its microphone was silent, and then the
  app sends something only every 0.4 seconds.
- **A computer without any network, and its whispers,** were not measured again.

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
| `--wait` | Wait until the old connection fails, as Null9 did at first |
| `--whispers` | Whisper to another channel in place of talking |
| `--fade 5` | The Wi-Fi loses everything for 5 seconds before it goes |
| `--linger 20` | Mobile data stays for 20 seconds once the Wi-Fi is back |
| `--untold` | The system doesn't tell the app about the move |
| `--no-delay` | For a kernel without `sch_netem` |
| `--phone ADDRESS` | Move the phone that `adb` sees. It reaches this computer at that address |

Use an emulator for `--phone`, with the test app installed and no other Null9 on it: the test runs
`adb root`, changes firewall rules, and ends the app. Use a new database each time.
