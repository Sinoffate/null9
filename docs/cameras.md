# What cameras cost

How a camera is encrypted is in [Call keys](call-keys.md#cameras), and how it looks is in
[Social screens](design/social-screens.md#cameras-in-calls). These are the numbers behind the
sizes and the limit of 10 cameras in a call, which a server can change.

## What is sent

Each camera goes out in up to three sizes at once, as VP8. The app asks for the smallest one that
fills a tile, and for nothing while the tile is off the screen.

| Size | Pictures a second, at most | Bitrate, at most |
| --- | --- | --- |
| 320 by 180 | 15 | 120 kbps |
| 640 by 360 | 25 | 400 kbps |
| What the person chose: 360, 720 or 1080 lines | 30 | 500, 1,500 or 2,500 kbps |

WebRTC gives cameras its lowest priority. If the voices of the call still suffer, the app pauses
cameras before shared screens, the smallest first.

## On the media server

A call with 24 people who receive everything, 5 or 10 people who send, for one minute with
LiveKit 1.14.1 on two cores of a virtual machine, on 2026-12-30. The simulated cameras send
about twice as much in the small size as the app does.

| In the call | Processor | Memory | Packets a second | Sent |
| --- | --- | --- | --- | --- |
| One shared screen, no camera | 16% | 199 MB | 25,000 | 161 Mbps |
| 5 cameras | 11% | 198 MB | 11,100 | 37 Mbps |
| 10 cameras | 14% | 256 MB | 15,900 | 71 Mbps |

So the upload is the limit, not the processor. With the bitrates of the app, 10 cameras in small
tiles are about 1.2 Mbps for each person who sees them. Someone who makes one large receives up to
2.5 Mbps more.

Repeat it with `python -m callbench.load --minutes 1 --cameras 10`, as the
[delay and quality tests](../tests/media/README.md#load-test) say.

## In the app

The Linux app in a window of 1280 by 720, with every camera on screen, while one person talks.
Medians of three runs of 15 seconds, on the same machine that also ran the 10 senders.

| Cameras of others | Received | Decoding | The whole app | Memory | Voice missing |
| --- | --- | --- | --- | --- | --- |
| None | 0 | 0 | 57% of one core | 372 MB | 0% |
| 5, at 640 by 360 | 128 pictures a second, 2.5 Mbps | 9% of one core | 133% | 480 MB | 0.07% |
| 10, at 320 by 180 | 149 pictures a second, 1.2 Mbps | 6% | 123% | 501 MB | 0% |
| 10, all hidden | 0 | 0 | 49% | 498 MB | 0% |

- **Decoding is cheap.** Nearly all of the rest is drawing, because this machine has no graphics
  card and draws everything with its processor. It was not measured on one that has.
- **Voices stay whole.** They waited longer in the jitter buffer: 45 ms without cameras, 67 with 5
  and 83 with 10. It stayed at 90 with all of them hidden, so this comes from the senders that
  filled the same machine, not from receiving cameras.
- **Not measured:** Windows and Android, and what sending a real camera costs.

`integration_test/cameras_load.dart` repeats it, as the
[README of the app](../app/README.md) says.
