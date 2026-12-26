# 0001: Build on LiveKit with a Flutter app and Rust services

**Status:** Proposed, 2026-12-25. Step 2 of the roadmap confirms or replaces it.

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

## What follows

- LiveKit encrypts media end to end, but key handling is ours to build.
- LiveKit's Flutter page lists Linux but does not mention screen sharing there.
  Test that first. The fallback is LiveKit's Rust kit.
- The app uses LiveKit only through our own interface, so it can be replaced.

## Sources

- [LiveKit server](https://github.com/livekit/livekit/blob/master/README.md)
- [LiveKit Flutter kit](https://pub.dev/packages/livekit_client/versions/2.8.1)
- [LiveKit Rust kit](https://github.com/livekit/rust-sdks)
- [LiveKit encryption](https://docs.livekit.io/transport/encryption/)
