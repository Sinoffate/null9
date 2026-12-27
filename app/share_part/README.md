# Share part

A small program that shares one screen or window into a call, or a stream from OBS. The
Linux app starts it under Wayland, where Flutter's kit can't share single windows
([#216](https://github.com/Sinoffate/null9/issues/216)). The apps for Windows and Linux start
it for OBS ([#310](https://github.com/Sinoffate/null9/issues/310)). The app's side is in
`app/lib/call/separate_share.dart` and `share_part.dart`.

Read "Sharing from a separate part" in [docs/call-keys.md](../../docs/call-keys.md) before
changing anything here. It says what the program may know, and when it must stop. The design
for OBS is in [docs/obs-streams.md](../../docs/obs-streams.md).

| File | What is in it |
| --- | --- |
| `src/protocol.rs` | What the app and the program say to each other |
| `src/run.rs` | Does what the app says, and ends the program |
| `src/share.rs` | The keys, the encryption and the connection to the media server |
| `src/checks.rs` | What must be true before a picture may leave |
| `src/capture/` | Pictures of what the person chose. Only on Linux |
| `src/process/` | Pipes, the port for OBS, and keeping other programs out of its memory, for each system |
| `src/obs/door.rs` | Reads the web requests from OBS, and refuses all others |
| `src/obs/receiver.rs` | Takes the stream from OBS |
| `src/obs/h264.rs` | Rebuilds each frame from the parts that may leave |
| `src/obs/sound.rs` | Decodes the sound from OBS, and gives it on without a pause |
| `src/obs/measure.rs` | Finds out whether a stream is more than the server allows |
| `patches/` | Our small changes to LiveKit's Rust kit and to `str0m-rust-crypto` |
| `prepare_kit.py` | Gets both and WebRTC, checks their hashes, and applies the changes |

## Build and test it

You need Rust and a LiveKit server for the tests. On Linux you also need clang 21 or newer and
the GLib headers (`libglib2.0-dev`), and on Windows Visual Studio's C++ tools. The two `CC` and
`CXX` below are for Linux only.

```sh
python3 -I prepare_kit.py
export CC=clang-21 CXX=clang++-21
export LIVEKIT_SERVER=/path/to/livekit-server
cargo test
```

The tests start the server themselves and run real calls. Those in `tests/calls.rs` run on Linux
only, because they share a screen. They use a program with a made-up
picture, `examples/made_up_picture.rs`, because a test can't choose something in the
desktop's window. `cargo test --test calls` or `--test obs` alone does not build that program
again after a change, so run `cargo build --examples` first.

`tests/obs.rs` has a made-up OBS. To try a real one, set it up as follows, start this test, and
press Start Streaming within a minute:

```sh
cargo test --test obs -- --ignored
```

- Stream: service WHIP, server `http://127.0.0.1:47009/obs`, and as the bearer token the
  `PASSWORD` in `tests/obs.rs`.
- Output: an H.264 encoder and a keyframe interval of 1 second. Video: 30 frames in a second.

OBS from Flathub has WHIP. OBS's own package for Ubuntu does not.

The app's own tests of whole calls share with that program too. Name it when you run
`watch_share_test.dart`, as [the app's README](../README.md) says:

```sh
export NULL9_SHARE_PART=$PWD/target/debug/examples/made_up_picture
```

## Put it into the app

```sh
cargo build --release
(cd .. && flutter build linux --release) # Or windows.
```

The build of the app puts the program next to the app if it is there. Without it, the app
offers no stream from OBS, and shares no single windows under Wayland. On GitHub, the app builds
do both steps, and fail without the program.

## A new version of the kit

The same goes for `str0m-rust-crypto`.

1. Change the version in `Cargo.toml`, and the version and hashes in `prepare_kit.py`.
   `WEBRTC_TAG` in the crate `webrtc-sys-build` names the WebRTC version.
2. Make the patch fit again, or find that it is no longer needed.
3. Run the tests, and ask a security engineer to review the change.
