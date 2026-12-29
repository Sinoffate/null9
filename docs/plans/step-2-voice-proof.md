# Step 2: prove the voice and screen sharing

**Status:** Targets agreed by the project owner, 2026-12-26. The privacy target was
made stricter after a security review the same day.

Null9 passes step 2 when the group holds a one-hour encrypted call between
Windows, Linux and Android, with desktop screen sharing, and every target below
is met.

## Test conditions

All targets use the same setup, so that results can be compared.

- **Server:** one Linux machine with 2 CPU cores and 4 GB of memory.
- **Network:** 30 ms round trip between each person and the server, no loss,
  unless a row says otherwise.
- **Real call:** the group, with at least one person on each platform.
- **Load test:** 25 simulated people in one channel, 5 talking at once, one
  screen shared to everyone else.
- **Encryption:** on for every measurement, including the load test's media
  where the tool allows it. State it where it does not.

## Targets

| What | Target | How it is measured |
| --- | --- | --- |
| Voice delay, desktop to desktop | Median 120 ms or less, 95% under 150 ms | Click played into one microphone, recorded at the other speaker |
| Voice delay with Android | Median 180 ms or less | Same, with the phone's own speaker and microphone |
| Voice quality, good network | Within 0.2 of Opus alone on the ViSQOL scale | Same speech clips through Opus only, then through a call |
| Voice quality, 5% random packet loss | Within 0.5 of Opus alone, no gap over 100 ms | Same clips with loss added on the network |
| Listening test | Most listeners rate Null9 equal to or better than TeamSpeak | Blind comparison, at least 5 people |
| Screen sharing | 1080p at 28 frames a second or more, 250 ms delay or less | On-screen timer filmed next to the viewer's screen |
| Server CPU in the load test | 50% or less of the machine | Average over 10 minutes |
| Server memory in the load test | 1 GB or less, growing under 10% in an hour | Media server process only |
| Reconnecting | Voice back within 5 s after a 10 s network cut, with no clicks | Network cut on each platform |
| One-hour call | No crash, and no one dropped by the app or server | Real call |
| Privacy | With full control of both servers, no audio or video can be recovered, none can be faked as coming from someone in the call once people have compared the call code and until the app shows it as not compared, and nobody can listen without appearing in everyone's list | Security engineer attacks a test call, including by changing what the server tells the apps |

Most rows are measured in [#4](https://github.com/Sinoffate/null9/issues/4). The rest come from:

- Reconnecting: [#11](https://github.com/Sinoffate/null9/issues/11).
- Privacy: [#13](https://github.com/Sinoffate/null9/issues/13).
- Listening test and one-hour call: [#19](https://github.com/Sinoffate/null9/issues/19), which closes step 2.

Voice uses Opus at 48 kHz, mono, 96 kbps. LiveKit's Flutter kit defaults to
48 kbps, so this must be set. Screen sharing uses 5 Mbps, LiveKit's own preset
for 1080p at 30 frames a second.

### Screen sharing beyond the target

The app sets no limit of its own on resolution or frame rate. The person sharing
picks both. Their hardware, their connection and the server's upload speed set the
real limit, and the app lowers quality instead of freezing when it is reached.

1080p at 28 frames a second is the minimum to pass. [#4](https://github.com/Sinoffate/null9/issues/4) also records 1080p,
1440p and 4K at 60 frames a second, and 1080p at 144, so that we know what works.
These have no pass mark.

Encoding and decoding use the graphics hardware where the machine has it, and fall
back to software where it does not. This is [#27](https://github.com/Sinoffate/null9/issues/27).

In step 3, the app also checks a person's computer and connection when they open the
share window, and recommends settings that stay smooth. This is [#29](https://github.com/Sinoffate/null9/issues/29), and it builds on #27.

### Why these numbers

- **Delay.** ITU-T G.114 says most uses feel natural under 150 ms. A small
  university test measured Jitsi, which also uses WebRTC, at 235 ms there and
  back on a local network, or about 118 ms one way. That makes 120 ms demanding
  but realistic. In the [first tests](https://github.com/Sinoffate/null9/pull/66) the median was
  101 ms, of which about 18 ms was the test's own recording. That leaves about
  37 ms for a real microphone and speaker. If they need more, try 10 ms packets.
- **Quality.** Comparing with Opus alone shows what the app and network cost,
  whatever the voice. The 0.2 and 0.5 limits are our estimates. The first
  baseline run may show that they need changing; if so, the project owner decides.
- **Server.** The load test sends roughly 18,000 packets a second. LiveKit's
  published results work out at about 38,000 to 75,000 packets a second for each
  core, so 50% of two cores leaves room.
- **Upload speed matters more than CPU.** One 5 Mbps screen share to 24 people
  needs about 120 Mbps of upload from the server. A 10-person call needs about
  45 Mbps. Many home connections cannot do this. Voice takes
  108 kbps from each person talking to each listener, and about 9 kbps from someone
  unmuted but quiet. A call of 25 with everyone unmuted and 5 talking needs about
  17 Mbps for voice alone. In loud rooms silence is not detected, so the worst case
  is about 65 Mbps.

## Risks to settle first

1. **Linux screen sharing.** The Flutter kit's current README now says screen
   sharing works on all platforms. Nobody has tested it for Null9. It must work
   on Wayland (GNOME and KDE) and on X11.
2. **Hardware encoding on the desktop.** From reading the source, the Flutter kit's
   media library uses WebRTC's built-in encoders on Windows and Linux. The Rust kit
   lists hardware encoding on Linux for NVIDIA and AMD, but none for Windows. Expect
   to add some of this ourselves with either kit. [#27](https://github.com/Sinoffate/null9/issues/27) finds out how much.
3. **Lost packets with encryption on.** The Flutter kit turns off its duplicate
   audio packets (RED) whenever end-to-end encryption is on. The 5% loss target
   therefore depends on Opus's built-in repair. In the [first tests](https://github.com/Sinoffate/null9/pull/66),
   random loss met the target, with a longest gap of 80 ms. Bursts of about 60 ms
   did not: the longest gap was 230 ms, or 160 ms with 10 ms packets. The project
   owner decided on 2026-12-26 that step 2 passes on random loss. [#4](https://github.com/Sinoffate/null9/issues/4) records
   bursts with no pass mark, and [#72](https://github.com/Sinoffate/null9/issues/72) improves them in step 3,
   where the limit is [200 ms](../voice-settings.md#sending-lost-voice-again).
4. **What the server can still see.** Whoever runs the server can see who speaks
   and when, but not what they say. Turning off silence detection would not hide
   this, so it stays on. It saves upload, and in the
   [first tests](https://github.com/Sinoffate/null9/pull/66) it cost little or no quality.
5. **Packet sizes.** Opus normally varies packet size with the sound, and sizes
   stay visible after encryption. A constant bitrate hides this, and the
   [first tests](https://github.com/Sinoffate/null9/pull/66) found no measurable loss of quality at 96 kbps. LiveKit has
   no setting for it, so the app needs its own change, in [#67](https://github.com/Sinoffate/null9/issues/67).

The first two risks decide the client kit in [#7](https://github.com/Sinoffate/null9/issues/7). Compare three options:

- Flutter for everything.
- Flutter for the interface, with the Rust kit handling media.
- The Rust kit for everything.

Prefer the one that shares screens on Linux and uses the graphics hardware without
keeping our own copy of the WebRTC library.

## Work that runs at the same time

Each track owns its own files, with two exceptions:

- `deploy/` belongs to D, except `deploy/livekit.yaml`, which belongs to A.
- `app/` belongs to B. The network engineer adds encryption and reconnecting there
  in separate files, and agrees any change to B's files with B first.

| Track | Lead | Owns | Waits for |
| --- | --- | --- | --- |
| A. Call server and measurements | `network-engineer` | `deploy/livekit.yaml`, `tests/media/` | Nothing |
| B. Test client and screen sharing | `software-engineer` | `app/` | Nothing |
| C. Call encryption | `security-engineer` | `docs/security-model.md`, key design | Nothing |
| D. Hosting and builds | `infrastructure-engineer` | `deploy/`, `.github/workflows/` | Nothing |
| E. App design | `ux-engineer` | Design and user flows | Nothing |
| F. Accounts, channels and chat (step 3) | `software-engineer` | `server/` | Nothing |
| G. Review and clean-up | `qc-reviewer`, `tech-debt-engineer` | Every pull request | First pull request |

A lead whose track grows may split it between helpers, as long as each helper
has its own issue and its own files.

Only four things make one track wait for another:

1. The client kit choice ([#7](https://github.com/Sinoffate/null9/issues/7)) decides how D builds the app. It uses the first
   findings from [#27](https://github.com/Sinoffate/null9/issues/27).
2. The key design ([#12](https://github.com/Sinoffate/null9/issues/12)) comes before keys go into the client ([#9](https://github.com/Sinoffate/null9/issues/9)).
3. The call access token format ([#17](https://github.com/Sinoffate/null9/issues/17)) comes before the client uses real sign-in.
   Until then the client uses tokens made by a development script.
4. Measurements against targets ([#4](https://github.com/Sinoffate/null9/issues/4)) need the client ([#8](https://github.com/Sinoffate/null9/issues/8)), keys ([#9](https://github.com/Sinoffate/null9/issues/9))
   and the final voice settings ([#67](https://github.com/Sinoffate/null9/issues/67)).

## Tasks

| Task | Owner | Needs |
| --- | --- | --- |
| [#1](https://github.com/Sinoffate/null9/issues/1) Run a pinned LiveKit server | `network-engineer` | |
| [#2](https://github.com/Sinoffate/null9/issues/2) Build the delay and quality tests | `network-engineer` | |
| [#3](https://github.com/Sinoffate/null9/issues/3) Load test the server | `network-engineer` | [#1](https://github.com/Sinoffate/null9/issues/1) |
| [#4](https://github.com/Sinoffate/null9/issues/4) Measure the client against every target | `network-engineer` | [#2](https://github.com/Sinoffate/null9/issues/2), [#3](https://github.com/Sinoffate/null9/issues/3), [#9](https://github.com/Sinoffate/null9/issues/9), [#10](https://github.com/Sinoffate/null9/issues/10), [#27](https://github.com/Sinoffate/null9/issues/27), [#67](https://github.com/Sinoffate/null9/issues/67) |
| [#5](https://github.com/Sinoffate/null9/issues/5) Test Linux screen sharing | `software-engineer` | |
| [#7](https://github.com/Sinoffate/null9/issues/7) Choose the client kit | `software-engineer` | [#5](https://github.com/Sinoffate/null9/issues/5), first findings from [#27](https://github.com/Sinoffate/null9/issues/27) |
| [#8](https://github.com/Sinoffate/null9/issues/8) Hold a call on all three platforms | `software-engineer` | [#7](https://github.com/Sinoffate/null9/issues/7) |
| [#9](https://github.com/Sinoffate/null9/issues/9) Encrypt calls with the agreed keys | `network-engineer` | [#8](https://github.com/Sinoffate/null9/issues/8), [#12](https://github.com/Sinoffate/null9/issues/12) |
| [#67](https://github.com/Sinoffate/null9/issues/67) Send voice at a constant bitrate from the app | `network-engineer` | [#8](https://github.com/Sinoffate/null9/issues/8) |
| [#10](https://github.com/Sinoffate/null9/issues/10) Share a screen from Windows and Linux | `software-engineer` | [#8](https://github.com/Sinoffate/null9/issues/8) |
| [#27](https://github.com/Sinoffate/null9/issues/27) Use graphics hardware for screen sharing | `network-engineer` | [#7](https://github.com/Sinoffate/null9/issues/7) to finish |
| [#11](https://github.com/Sinoffate/null9/issues/11) Reconnect without help | `network-engineer` | [#8](https://github.com/Sinoffate/null9/issues/8) |
| [#12](https://github.com/Sinoffate/null9/issues/12) Design the call keys | `security-engineer` | |
| [#13](https://github.com/Sinoffate/null9/issues/13) Try to listen in from the server | `security-engineer` | [#9](https://github.com/Sinoffate/null9/issues/9) |
| [#14](https://github.com/Sinoffate/null9/issues/14) Package the server for one Linux machine | `infrastructure-engineer` | |
| [#15](https://github.com/Sinoffate/null9/issues/15) Build the client automatically | `infrastructure-engineer` | [#7](https://github.com/Sinoffate/null9/issues/7) |
| [#16](https://github.com/Sinoffate/null9/issues/16) Design the main screens and call controls | `ux-engineer` | |
| [#17](https://github.com/Sinoffate/null9/issues/17) Issue call access tokens | `software-engineer` | |
| [#18](https://github.com/Sinoffate/null9/issues/18) Accounts, channels and chat service | `software-engineer` | |
| [#19](https://github.com/Sinoffate/null9/issues/19) Hold the one-hour call and close step 2 | `planner` | [#4](https://github.com/Sinoffate/null9/issues/4), [#11](https://github.com/Sinoffate/null9/issues/11), [#13](https://github.com/Sinoffate/null9/issues/13) |

Opus 1.6 features are not in step 2. In May 2026 a WebRTC developer said there
were no immediate plans to support one of them, so using them could mean changing
the WebRTC library ourselves. Later [measurements](../voice-settings.md#the-version-of-opus)
showed no gain from them.

## Out of scope

Real sign-in inside the test client, the finished interface, video cameras,
Android screen sharing, installers, and app store releases.

## Sources

- [LiveKit Rust kit](https://github.com/livekit/rust-sdks)
- [Media library behind the Flutter kit](https://github.com/webrtc-sdk/libwebrtc)
- [ITU-T G.114](https://www.itu.int/rec/T-REC-G.114/index.html)
- [Delay measurements of seven call tools](https://mm.aueb.gr/publications/7c4be7d2-6799-47d6-8a9e-3a9c923b1b30.pdf)
- [LiveKit benchmarks](https://docs.livekit.io/transport/self-hosting/benchmark/)
- [LiveKit Flutter kit](https://github.com/livekit/client-sdk-flutter)
- [ViSQOL](https://github.com/google/visqol)
- [WebRTC developers on newer Opus features](https://groups.google.com/g/discuss-webrtc/c/dgOqXzxKpLo)
