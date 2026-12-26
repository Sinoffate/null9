# Null9 app

A test client for calls on Windows, Linux and Android. You can join and leave a call,
mute, choose a microphone and speaker, and share a screen or window. The real screens
come in step 3 of the [roadmap](../docs/roadmap.md).

**For testing only.** Everyone in a call types the same test key, which encrypts it. The
[real call keys](../docs/call-keys.md) replace this in
[#9](https://github.com/Sinoffate/null9/issues/9).

## Run it

You need Flutter 3.50.4, its
[tools for your system](https://docs.flutter.dev/get-started/install), and
[rustup](https://rustup.rs). The build uses it to get the right Rust version for the
[call key library](../call-keys/bridge/README.md).

```sh
flutter run
```

The app then asks for:

- **Server address:** `wss://` and the name of a [test server](../docs/self-hosting.md).
  `ws://` works only for a server on the same machine.
- **Call token:** from the [Null9 server](../docs/server-api.md), or made by hand with
  `livekit-server create-join-token`.
- **Test key:** at least 16 plain letters, numbers or symbols. Agree on it somewhere
  other than the Null9 server.

## What works where

| | Windows | Linux, X11 | Linux, Wayland | Android |
| --- | --- | --- | --- | --- |
| Voice | Not tested | Works | Not tested | Not tested |
| Share a screen | Not tested | Works | Works in our kit test. The desktop asks twice | No |
| Share a window | Not tested | Works | No. The kit crashes, so the app does not offer it | No |

[#5](https://github.com/Sinoffate/null9/issues/5) has the details of the Linux tests.

## Where things are

- `lib/call/call_service.dart` is the only thing the screens know about calls. It also
  has deafen, push to talk, volume per person, microphone level and limits on shares,
  which the test client does not show.
- `lib/call/livekit_call_service.dart` and `call_encryption.dart` are the only files that
  use LiveKit.
- `lib/call/keys/` is generated, and calls the Rust library in `call-keys/`. Load that with
  `call_key_library.dart`. Calls do not use it yet.
- `lib/ui/` has the screens.
- `lib/notifications/` decides what to notify about. `desktop_notices.dart` is the only file
  there that uses the system's notifications. Nothing starts it yet.
- `lib/updates/` has the Updates page.

## Patch notes

[CHANGELOG.md](CHANGELOG.md) ships inside the app, so its Updates page shows the notes
without a network. Add a line there, in plain words, with every change that people will
notice. The top entry is the installed version, and a test fails if it differs from
`pubspec.yaml`.

"Check for updates" reads this repository's published GitHub releases, and only when
someone presses it. For the app to see a release:

- The tag is the version alone, such as `0.3.0`, without a `v`.
- It is not marked as a draft or a prerelease.
- Its description is that version's entry from the changelog. The app shows headings,
  lists and paragraphs, and leaves any other formatting as typed.

The app does not download or install anything yet.

## Check a change

```sh
dart format --output=none --set-exit-if-changed .
flutter analyze
flutter test
```

`integration_test/call_test.dart` makes real calls. It needs a desktop, a microphone that
hears some sound, speakers, and a local media server:

```sh
livekit-server --dev --bind 127.0.0.1
```

Then, in another terminal:

```sh
token() {
  livekit-server --keys "devkey: secret" create-join-token \
    --room test --identity "$1" | sed -n 's/^Token: *//p'
}
export NULL9_TEST_SERVER=ws://127.0.0.1:7880
export NULL9_TEST_TOKEN_A=$(token ana) NULL9_TEST_TOKEN_B=$(token ben)
flutter test integration_test/call_test.dart -d linux
```

`key_agreement_test.dart` agrees on call keys through a real
[Null9 server](../docs/server-api.md) that has `NULL9_CALL_SIGNING_KEY` set, and needs no
media server or microphone. Use a server made for this, because the test leaves accounts
behind. Create the account `ann` with `null9-server create-admin ann`, then:

```sh
NULL9_SERVER=127.0.0.1:8080 NULL9_PASSWORD=... \
  flutter test integration_test/key_agreement_test.dart -d linux
```
