# Share part

A small program that shares one screen or window into a call. The Linux app starts it
under Wayland, where Flutter's kit can't share single windows
([#216](https://github.com/Sinoffate/null9/issues/216)). The app's side is in
`app/lib/call/separate_share.dart` and `share_part.dart`.

Read "Sharing from a separate part" in [docs/call-keys.md](../../docs/call-keys.md) before
changing anything here. It says what the program may know, and when it must stop.

| File | What is in it |
| --- | --- |
| `src/protocol.rs` | What the app and the program say to each other |
| `src/run.rs` | Does what the app says, and ends the program |
| `src/share.rs` | The keys, the encryption and the connection to the media server |
| `src/checks.rs` | What must be true before a picture may leave |
| `src/capture.rs` | Pictures of what the person chose |
| `src/process.rs` | Pipes, and keeping other programs out of its memory |
| `patches/` | Our small change to LiveKit's Rust kit |
| `prepare_kit.py` | Gets that kit and WebRTC, checks their hashes, and applies the change |

## Build and test it

You need Linux, Rust, clang 21 or newer, the GLib headers (`libglib2.0-dev`), and a LiveKit
server for the tests.

```sh
python3 -I prepare_kit.py
export CC=clang-21 CXX=clang++-21
export LIVEKIT_SERVER=/path/to/livekit-server
cargo test
```

The tests start the server themselves and run real calls. They use a program with a made-up
picture, `examples/made_up_picture.rs`, because a test can't choose something in the
desktop's window. `cargo test --test calls` alone does not build that program again after a
change, so run `cargo build --examples` first.

The app's own tests of whole calls share with that program too. Name it when you run
`private_call_test.dart`, as [the app's README](../README.md) says:

```sh
export NULL9_SHARE_PART=$PWD/target/debug/examples/made_up_picture
```

## Put it into the app

```sh
cargo build --release
(cd .. && flutter build linux --release)
```

The build of the app puts the program next to the app if it is there. Without it, the app
still shares whole screens under Wayland, but not single windows. On GitHub, the app builds
do both steps, and fail without the program.

## A new version of the kit

1. Change the version in `Cargo.toml`, and the version and hashes in `prepare_kit.py`.
   `WEBRTC_TAG` in the crate `webrtc-sys-build` names the WebRTC version.
2. Make the patch fit again, or find that it is no longer needed.
3. Run the tests, and ask a security engineer to review the change.
