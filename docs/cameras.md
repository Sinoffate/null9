# Cameras

How a camera is encrypted is in [Call keys](call-keys.md#cameras), and how it looks is in
[Social screens](design/social-screens.md#cameras-in-calls). These are the numbers behind the
sizes and the limit of 10 cameras in a call, which a server can change, and the rules for what is
behind a person.

## What is behind a person

On Windows and Linux, a person can blur their room or have one plain color instead. The choice and its
words are in the [drawings](design/fourth-calls-and-streams-screens.md#what-is-behind-you), and how
well it works is in the [trial](../tests/blur/README.md). `app/packages/camera_background/` does it.

- **A guard stands between the camera and everything else,** from before anything shows or sends the
  camera until after it has stopped, also while the room shows as it is. The preview, all sizes and the
  encryption get their picture from there. If it can't be put there, the camera doesn't start.
- **It gives out a changed picture or none.** Nothing leaves until the effect runs, and nothing when it
  gives an error, crashes or takes longer than 33 ms on average over 30 pictures.
- **Too slow:** it tries again after 10 seconds, then after 20, without showing anything. The third time
  it stops. After an error it stops at once. Then only "Try again" starts it. Five good minutes
  give it all its tries back.
- **Only a press by the person shows the room.** Changing the choice during a call makes a second
  picture for that person alone, and the others keep the old one until "Use it".
- **The track is muted while nothing leaves,** so that others see no old picture. The list of the
  channel can still show that the camera is on.
- **It makes way for games.** Its thread has a lower priority, and it takes every second picture when one
  takes more than 20 ms or when the thread waits for the processor more than an eighth of the time.
- **Android has none yet.** It waits for a try on a real phone.

## What is sent

Each camera goes out in up to three sizes at once, as VP8. The app asks for the smallest one that
fills a tile, and for nothing while the tile is off the screen. On a phone, that is also while the screen
is off or another app is in front, and on a computer while the window is minimized.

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
