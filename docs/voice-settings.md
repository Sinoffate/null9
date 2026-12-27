# Voice settings

What the app should ask Opus for, and the measurements behind each choice. All of them
come from the [delay and quality tests](../tests/media/README.md) on 2026-12-26:
encrypted calls between two Chromium clients, 30 ms round trip to the server, 24 calls
for each figure, one speech clip, and no real microphone or speaker.

## Settings

| Setting | Value | Why |
| --- | --- | --- |
| Bitrate | 96 kbps, mono | Within 0.04 of Opus alone on a good network. LiveKit's own default is lower |
| Constant bitrate | On (`cbr=1`) | While someone talks, packet sizes reveal nothing, at no measured cost in quality |
| Silence detection (DTX) | On | Someone who is quiet sends 9 kbps instead of 108, and words stay intact. See below |
| Opus repair (`useinbandfec`) | On | The only copy of a lost packet, because LiveKit turns its own duplicates (RED) off in encrypted calls |
| Sound in each packet | 20 ms | 10 ms is faster but doubles the packets. See below |

LiveKit has no setting for constant bitrate, in its web client or in the app's Flutter
kit. The test adds `cbr=1` to the Opus line of the server's answer before the browser
reads it, and the browser then sends packets of one size. The app makes the same edit, in
`app/lib/call/constant_bitrate.dart`. In real calls on Linux, its packets had one size too.

## Constant or variable bitrate

| | Variable | Constant |
| --- | --- | --- |
| Packet sizes seen in one 11-second stream | 117 | 1 |
| Median delay, no loss | 101 to 102 ms | 101 ms |
| Speech score, no loss (Opus alone: 4.52) | 4.48 to 4.51 | 4.51 |
| Speech score, 5% loss | 4.22 to 4.24 | 4.24 |
| Data sent, with packet headers | About 82 kbps for this clip | 108 kbps, always |

## Silence detection

Without it, a person who is unmuted but quiet uses as much as one who is talking.

| Constant bitrate, no loss | Off | On |
| --- | --- | --- |
| Median delay | 104 ms | 100 to 103 ms |
| Score of speech without long pauses (Opus alone: 4.52) | 4.51 | 4.51 |
| Score of the words between 2-second pauses (Opus alone: 3.78) | 3.77 | 3.68 |
| Sent by someone quiet, with packet headers | 108 kbps | 9 kbps |
| Server upload for 25 unmuted people, 5 of them talking | 65 Mbps | 17 Mbps |

- The last row is calculated from the measured rates.
- The clip with pauses has faint room noise, which lowers its scores with Opus alone too.
- The first 100 ms after each pause arrived as clear and as loud with it as without.
- At 5% loss, the words scored 3.33 with it and 3.46 without.
- It worked with room noise at -60 and -50 dB, but not at -40 dB. A noisy room therefore
  saves nothing unless the app removes the noise first. It does that on Windows and Linux
  now, but people can turn it off, so 65 Mbps stays the worst case.
- It shows the server when someone speaks. The server can see that anyway, because each
  packet carries a loudness value ([call keys](call-keys.md)).

## Who is talking

The app measures this itself, in `app/lib/call/talking.dart`. The media server's word does
not count. Every 150 ms the app asks the media library about each voice. Someone is talking
when both of these are true:

- At least a third of the sound since the last look was really decoded. Sound that can't be
  decrypted, and the pauses that silence detection leaves out, are not.
- The loudest part is above about -34 dB, with the person's volume divided out. For someone
  played without any volume, or while deafened, only the first point counts.

The first 0.4 seconds of a new track do not count, because the media library starts a closed
microphone with a click of up to 14 ms. The sign goes out after three looks without sound. Measured on Linux on 2026-12-26, in a
debug build:

- It appeared 7 to 137 ms after the sound in 24 of 25 tries, and after 288 ms in one.
- With 24 other people sending, it took 9 to 10% of one processor core more.

## Where the delay goes

| Part | 20 ms packets | 10 ms packets |
| --- | --- | --- |
| Network, both halves | 30 ms | 30 ms |
| Filling a packet | 20 ms | 10 ms |
| Jitter buffer | 32 ms | 33 ms |
| The test's own recording path | About 18 ms | About 18 ms |
| **Sum of the parts** | **100 ms** | **91 ms** |
| **Measured median** | **101 ms** | **93 ms** |

A real call replaces the test's 18 ms with a microphone and a speaker. To stay under the
120 ms target, those two together may add about 37 ms with 20 ms packets, or about 45 ms
with 10 ms packets. The jitter buffer already aims for about 23 ms, close to one packet,
so asking it for less is unlikely to help. That has not been tried.

10 ms packets send about 11% more data and twice as many packets. They are the first
thing to try if real devices push the delay over the target.

## Sounds from a soundboard

A sound goes on a track of its own, so it never passes the microphone, its silence
detection or its noise removal.

- The track has the same settings as a voice, but with silence detection off. All packets
  of a sound have one size.
- After a sound the track sends silence for up to 5 seconds, and then nothing. The server
  can see when someone plays a sound and about how long it is, but not which one.
- WebRTC applies the sound options of the newest track to all of them, the microphone too.
  So this track asks for the same options as the microphone, and starts again when those
  change. With other options, the microphone's noise came through.
- In real encrypted calls on Linux, between two copies of the app on one computer, the
  voice arrived after 27 to 30 ms before a sound and 29 to 30 ms during one. The first
  sound of a call was heard after about 0.75 seconds, because its track has to start. Later
  ones took about 0.16 seconds.

## Lost packets

All rows use constant bitrate and lose 5% of packets in total.

| How packets are lost | Packet | Median delay | Speech score | Longest gap in 24 calls |
| --- | --- | --- | --- | --- |
| At random | 20 ms | 99 ms | 4.24 | 80 ms |
| At random | 10 ms | 101 ms | 4.22 | None |
| Bursts of about 60 ms | 20 ms | 100 ms | 4.23 | **230 ms** |
| Bursts of about 60 ms | 10 ms | 89 ms | 4.23 | **160 ms** |

Step 2 is judged on random loss, which meets the 100 ms gap target. Bursts leave longer
gaps, and real networks often lose packets in bursts, so we record them now and work on
them in step 3 (#72). Opus's repair data for one packet travels in the next one, so it
cannot cover two losses in a row, and asking the server to send again takes at least one
more trip. LiveKit's duplicate packets would help, but it switches them off in encrypted
calls.

## After a network cut

Nobody has to click anything. The app keeps the call, and sound returns by itself. The
[step 2 plan](plans/step-2-voice-proof.md) asks for voice within 5 seconds after a cut of
10 seconds. Measured on Linux on 2026-12-26, with both people cut off from both servers,
from the moment the network returned until both heard each other without another break:

| Cut | Before | Now | Runs now |
| --- | --- | --- | --- |
| 10 seconds | 4.1 to 6.2 s | 0.4 to 1.2 s | 15 |
| 30 seconds | Out of the call after 5 s | 1.4 to 1.9 s | 4 |

Five of these runs used the settings in `deploy/livekit.yaml` and an address that is
forwarded to the server, as a home router does.

The app must be able to reach the address that the media server announces (`--node-ip`).
If it can't, a call can still start, because the server reaches the app from its side, but
a cut of 10 seconds then takes 11 to 13 seconds to recover. A test server started with
`--node-ip 127.0.0.1` is such a case: it announces that address but doesn't listen on it.

Three things decide this:

- `allow_tcp_fallback: false` in `deploy/livekit.yaml`. If a connection breaks within 90
  seconds of its start, LiveKit's server assumes that UDP does not work and moves the call
  to TCP, which took 3.5 to 6 seconds and stopped sound that had already returned. When UDP
  really is blocked, apps still find TCP by themselves: after about 18 seconds if it is
  blocked in the middle of a call.
- `call_socket.dart` in the app ends an attempt to connect once it has taken too long. The
  kit only stops waiting for it. The attempt then went through after the network was back,
  and the server took it for a second copy of the same person and removed the first.
- `call_room.dart` in the app corrects a fault in the kit's version 2.16.0 that sometimes
  left people without incoming sound for 10 seconds.

A call also goes on while the Null9 server is away, because the media server carries the
sound. Not measured yet: Windows, Android, and a move from Wi-Fi to mobile data. Where UDP is
blocked from the start, sound took 13 seconds to return after a 10-second cut.
