# 0001: Build on LiveKit with a Flutter app and Rust services

**Status:** Accepted, 2026-12-26, after the tests in
[#5](https://github.com/Sinoffate/null9/issues/5) and the survey in
[#27](https://github.com/Sinoffate/null9/issues/27).

## Context

Null9 needs low-delay voice and screen sharing on Windows, Linux and Android,
hosted by its users, with no paid service behind it.

## Options

| Option | Gains | Costs |
| --- | --- | --- |
| LiveKit with our own app and services | Apache 2.0, self-hosted, single binary | Less control over the lowest network layer |
| Our own media server in Rust | Full control and tuning | Much more work before a first call, and more security risk |
| Extend Mumble or a similar app | Proven low-delay voice | Screen sharing and modern text chat still to build |

## Decision

Use the LiveKit server for media, Flutter for the app, and Rust with PostgreSQL
for accounts, channels, permissions and messages.

Use LiveKit's Flutter kit for calls on all three systems. On Linux under Wayland, a small
separate part built on LiveKit's Rust kit shares the screen instead:

| | Flutter kit | Rust kit |
| --- | --- | --- |
| Share a screen on GNOME | Works, but asks for permission twice | Works, asks once |
| Share a window on GNOME | Crashes | Works |
| Hardware H.264 encoding on Linux | None | NVIDIA and AMD, from reading the code |
| Hardware H.264 encoding on Windows | None | None built in |

Using the Rust kit for everything would mean moving all video into the Flutter screens
ourselves, on every system.

## What follows

- LiveKit encrypts media end to end, but key handling is ours to build.
- The Rust part joins the call as a second connection. The person needs a second call
  token, and the member list must still show them once.
- The Rust part needs the call keys. How it gets them must be added to
  [call keys](../call-keys.md) and approved by `security-engineer` before it is built.
- Our Linux build gains a Rust part, which needs Clang 21 or newer, and the CUDA and libva
  headers for hardware encoding.
- **Still open:** who shares the screen on Windows, until hardware encoding is tested
  there. Sharing on KDE under Wayland also needs a test on a real desktop.
- The app uses LiveKit only through our own interface, so it can be replaced.

## Sources

- [LiveKit server](https://github.com/livekit/livekit/blob/master/README.md)
- [LiveKit Flutter kit](https://pub.dev/packages/livekit_client/versions/2.16.0)
- [LiveKit Rust kit](https://github.com/livekit/rust-sdks)
- [LiveKit encryption](https://docs.livekit.io/transport/encryption/)
