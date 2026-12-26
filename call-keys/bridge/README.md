# Call key bridge

Lets the app, which is written in Dart, use the call key library, which is written in
Rust. `src/api.rs` is what the app can call. It has no rules of its own.

`flutter build`, `flutter run` and `flutter test` in `app/` build this by themselves,
through `app/hook/build.dart`.

## After a change in `src/api.rs`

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

The generator, the Dart package and the Rust crate must all have the same version.
