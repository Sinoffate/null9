# 0011: Build the media library ourselves, and decode in a program without keys

**Status:** Accepted, 2026-12-28, for [#381](https://github.com/Sinoffate/null9/issues/381).

## Context

The project owner wants streams to be decoded on the viewer's graphics card, with a switch to
turn it off. The library that `flutter_webrtc` downloads for Windows and Linux can't take
another decoder. Decoding on the card also hands video from other people to a graphics driver,
and such drivers have had many security holes.

## Options

For the opening:

| Option | Gains | Costs |
| --- | --- | --- |
| Our own build with a small patch | Same code as now, plus one opening. Works on both systems | Hours for each build, and we have to follow new versions ourselves |
| The static library that the share part uses | No build of our own | Lacks a change to WebRTC's sound code that the sound of a share needs |

For the decoder:

| Option | Gains | Costs |
| --- | --- | --- |
| A program of its own, without keys | A broken driver gives away only the video of that stream | One more program, and each picture is copied once more |
| Inside the app | Less code | A hole in a driver would reach the call keys and the key of the device |

## Decision

- Build `libwebrtc` in this repository from pinned commits, with patches that only add the
  opening and leave out H.265. Keep the files on a release here, and check their hash in every
  app build.
- Decode in a separate small program for each stream. It gets decrypted frames, and never a key.
  Windows runs it in an AppContainer: no network, no files of the person, no other
  programs. If that is not possible, the processor decodes.
- That program checks every frame before the driver gets it, and passes on plain H.264 only.
- The switch is on at first. Off means that the program never starts.

## What follows

- For a new version of `flutter_webrtc`, we make a new build first. Until then the old one stays.
  When WebRTC fixes a security hole, that takes us a day more than before.
- The build takes its tools from Google at the versions that WebRTC names, except for
  `depot_tools`, which is always the newest.
- Since 2026-12-29 the build also puts in a newer Opus than WebRTC's, from Chromium's own copy.
  When Opus fixes a security hole, we have to notice it ourselves until WebRTC catches up.
- For streams in H.265 ([#508](https://github.com/Sinoffate/null9/issues/508)), builds after
  `webrtc-m150.7871.10-4` can receive it, but only while the app gives a decoder for it. The parts
  of `libwebrtc` that decode it inside the app are taken out. The decoder is the separate
  program here, too, and it passes on plain H.265 only.
- For streams in AV1 ([#1149](https://github.com/Sinoffate/null9/issues/1149)), builds after
  `webrtc-m150.7871.10-5` can take a decoder of the app's, too. It is the same separate program. Its
  filter reads the whole header of each frame, and the driver gets only checked values and the
  compressed tiles. Where the card can't go on, WebRTC's decoder for AV1 in the app does, as before.
- Since 2026-12-30 a patch also puts two steps of ours around the encryption, because encrypted
  AV1 gives no picture without them. They know no key and leave the encryption itself as it is.
- Since 2026-12-30 another patch passes on an opening that WebRTC has itself: frames that are
  decrypted, but still encoded, for a buffer in memory. It adds no way around the encryption.
- Since 2026-12-31 one more patch lets the app tell the echo removal about sound that it plays on
  another device. That sound is never played, sent or recorded by the library.
- If `libwebrtc` gets openings like these, we can go back to its ready-made files.
