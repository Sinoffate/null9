# Null9 app

The Null9 app for Windows, Linux and Android. It signs in to a
[Null9 server](../docs/server-api.md), shows its servers and channels, and has chat with
threads and calls. Making channels, search, files, roles and the theme maker are not
there yet.

**Calls are for testing only.** Everyone in a call types the same test key, which encrypts
it. The [real call keys](../docs/call-keys.md) replace this in
[#9](https://github.com/Sinoffate/null9/issues/9).

## Run it

You need Flutter 3.50.4, its
[tools for your system](https://docs.flutter.dev/get-started/install), and
[rustup](https://rustup.rs). The build uses it to get the right Rust version for the
[call key library](../call-keys/bridge/README.md). On Linux you also need `libpulse` and
`libsecret` with their headers: `libpulse-dev libsecret-1-dev` on Ubuntu,
`libpulse libsecret` on Arch.

```sh
flutter run
```

Sign in with the address of a [Null9 server](../docs/self-hosting.md), or paste an invite.
An invite is the server's address and a code, such as `voice.example.org#code`. The address
must use HTTPS. `http://127.0.0.1:8080` works for a server on the same machine.

The app keeps its session in the system's key store, such as GNOME Keyring or KWallet on
Linux. Without one, it works but asks for the password each time it starts. Messages that
wait for the server are lost if the app is closed.

To try a call without a Null9 server, run the bare test client:

```sh
flutter run -t lib/main_test_client.dart
```

It asks for a LiveKit address, a call token and a test key.

## What works where

| | Windows | Linux, X11 | Linux, Wayland | Android |
| --- | --- | --- | --- | --- |
| Voice | Not tested | Works | Not tested | Not tested |
| Share a screen | Not tested | Works | Works in our kit test. The desktop asks twice | No |
| Share a window | Not tested | Works | No. The kit crashes, so the app does not offer it | No |

[#5](https://github.com/Sinoffate/null9/issues/5) has the details of the Linux tests.

## Where things are

- `lib/theme/` turns the few choices in a `Look` into every colour and size. No screen has
  colours of its own, apart from the squares with people's initials. Text stays readable
  whatever the look asks for.
- `lib/api/` talks to the Null9 server. Only `http_null9_api.dart` and `live_updates.dart`
  use the network.
- `lib/state/` holds what the app knows. `Session` applies live updates, and `Timeline`
  holds the messages of one channel or thread and sends each message once.
- `lib/screens/` has the screens.
- `lib/call/call_service.dart` is the only thing the screens know about calls.
  `livekit_call_service.dart` and `call_encryption.dart` are the only files that use
  LiveKit.
- `lib/call/keys/` is generated, and calls the Rust library in `call-keys/`. Load that with
  `call_key_library.dart`. Calls do not use it yet.
- `lib/ui/` has the test client's screens. The app reuses its share window and device
  menus.
- `lib/notifications/` decides what to notify about. `desktop_notices.dart` is the only file
  there that uses the system's notifications. Nothing starts it yet.
- `lib/updates/` has the Updates page.
- `icon/` has the app icon.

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

`integration_test/` makes real calls. It needs a desktop, speakers, a local media
server, and a microphone that hears someone talk without long pauses:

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

`integration_test/server_test.dart` signs in, chats and answers in a thread through a real
[Null9 server](../docs/server-api.md#running-it). It makes a new server and account each
time, so use a database that you can throw away. It needs a system key store and an
account named `ann` made with `create-admin`:

```sh
export NULL9_TEST_API=http://127.0.0.1:8080
export NULL9_TEST_PASSWORD="the password of ann"
flutter test integration_test/server_test.dart -d linux
```
