# Call key bridge

Lets the app, which is written in Dart, use the call key library, which is written in
Rust. `src/api.rs` is what the app can call, and `src/whispers.rs` for whispers, shared
screens and shared terminals. `src/terminals.rs` turns the pictures of a terminal into what the app
can draw, after `app/terminal_part/picture` has checked every value. `src/messages.rs` is the same for private messages, whose rules are in
`null9-messages`. They have no rules of their own.

`src/updates.rs` checks who signed a release, for the app's updater. `src/names.rs` finds
names that look like each other. They are here only so that the app has one Rust library.

`flutter build`, `flutter run` and `flutter test` in `app/` build this by themselves,
through `app/hook/build.dart`.

## After a change in `src/api.rs`, `src/messages.rs`, `src/names.rs`, `src/terminals.rs`, `src/updates.rs` or `src/whispers.rs`

[flutter_rust_bridge](https://github.com/fzyzcjy/flutter_rust_bridge) makes
`src/frb_generated.rs` and `app/lib/call/keys/`. Never edit those by hand.

```sh
cargo install flutter_rust_bridge_codegen --version 2.13.0 --locked
cd app
flutter_rust_bridge_codegen generate
dart format .
cd ../call-keys
cargo fmt --all
```

The generator, the Dart package and the Rust crate must all have the same version. The
"Call key bridge" check makes these files again on every pull request that touches
`call-keys/`, `app/lib/call/keys/` or the versions of the app's packages, and fails if anything
differs.
