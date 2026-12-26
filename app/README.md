# Null9 app

A test client for calls on Windows, Linux and Android. You can join and leave a call,
mute, choose a microphone and speaker, and share a screen or window. The real screens
come in step 3 of the [roadmap](../docs/roadmap.md).

**For testing only.** Everyone in a call types the same test key, which encrypts it. The
[real call keys](../docs/call-keys.md) replace this in
[#9](https://github.com/Sinoffate/null9/issues/9).

## Run it

You need Flutter 3.50.4 and its
[tools for your system](https://docs.flutter.dev/get-started/install).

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

## Push to talk

`packages/global_keys/` tells the app whether the talk key is held, also while a game is in
front. `lib/voice_input/` uses that, or how loud someone is, to open their microphone in a
call. The app's screens do not offer it yet.

| | Windows | Linux, X11 | Linux, Wayland |
| --- | --- | --- | --- |
| Keyboard key | Works | Works | GNOME and KDE, with the limits below |
| Mouse side button | Works | Works | No. The desktop's shortcut service has no mouse buttons |
| Ctrl, Shift, Alt or a lock key by itself | Works | Works | No |

What does not work, and what to do instead:

- **Windows, with a game running as administrator:** Windows hides keys from other apps, so
  the microphone stays closed. Run the game without administrator rights.
- **X11 with a separate screen locker, such as i3lock:** it does not tell apps that the
  screen is locked, so the talk key still opens the microphone. The lockers of KDE, Xfce, MATE
  and Cinnamon do.
- **Wayland with GNOME:** GNOME sometimes does not report that the key was let go, for
  example when Shift was pressed after it. The microphone then closes after 10 seconds. The
  same limit can end a long sentence if other keys are pressed meanwhile. Press again to go
  on.
- **Wayland with KDE Plasma before 6.8.4:** letting go of any other key also closes the
  microphone ([KDE bug 484525](https://bugs.kde.org/show_bug.cgi?id=484525)), which makes
  it a poor fit for games.
- **Other Wayland desktops:** not tested. Without the GlobalShortcuts portal it can't work.

On Wayland, an X11 session avoids all of these, where the system still offers one. The
measurements are in [#74](https://github.com/Sinoffate/null9/issues/74).

The package never listens to typing. On Windows and X11 it asks about the chosen key 100
times a second. X11 answers for the whole keyboard at once, so the package reads one bit and
clears the rest. On Wayland the desktop reports only the shortcuts the person agreed to.

## Where things are

- `lib/call/call_service.dart` is the only thing the screens know about calls. It also
  has deafen, push to talk, volume per person, microphone level and limits on shares,
  which the test client does not show.
- `lib/call/livekit_call_service.dart` and `call_encryption.dart` are the only files that
  use LiveKit.
- `lib/ui/` has the screens.
- `lib/voice_input/` has the microphone choices and decides when the microphone opens.
- `packages/global_keys/` watches the talk key and knows nothing about calls.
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

The talk key has tests of its own, in `packages/global_keys`:

```sh
dart test
# These press real keys, so use a machine nobody is working on.
NULL9_TEST_X11=1 xvfb-run -a dart test
```

To try a key by hand, also on Wayland, run `dart run example/watch.dart f9` there.

`integration_test/` makes real calls. It needs a desktop, a microphone that hears some sound,
speakers, X11 with `xdotool`, PulseAudio's `pactl`, and a local media server:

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
flutter test integration_test -d linux
```
