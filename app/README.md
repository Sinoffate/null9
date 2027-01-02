# Null9 app

The Null9 app for Windows, Linux and Android. It signs in to a
[Null9 server](../docs/server-api.md), shows its servers and channels, and has chat with
threads, files, search and calls. You can make channels and your own themes, and manage
roles and permissions.

**Calls are for testing only.** They are encrypted with [keys](../docs/call-keys.md) that the
people in a call agree on, and the app checks that by itself. To check that the server let in
no impostor, press "Encrypted" in the call and compare a code with someone. No outside expert has reviewed any of this.

## Run it

You need Flutter 3.50.4, its
[tools for your system](https://docs.flutter.dev/get-started/install), and
[rustup](https://rustup.rs). The build uses it to get the right Rust version for the
[call key library](../call-keys/bridge/README.md). On Linux you also need `libpulse` and
`libsecret` with their headers: `libpulse-dev libsecret-1-dev` on Ubuntu,
`libpulse libsecret` on Arch, and a C compiler. The first build downloads the noise model
with `curl`, which Windows already has, and keeps it in `packages/voice_cleaner/rust/model/`. The
models that find a person in a picture go to `packages/camera_background/rust/effect/model/`.
On Linux it also downloads the source of the voice Flite, into `packages/speech/rust/flite/`.
OpenSSL is built along with the call key library, which needs Perl. On Windows, install
[Strawberry Perl](https://strawberryperl.com) to its usual folder, `C:\Strawberry`, because the Perl of Git for Windows lacks parts. Keep the
repository in a folder with a short path there, because OpenSSL's own paths are long.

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
| Share a screen | Not tested | Works | Works on GNOME and KDE Plasma 5. The desktop asks what to share | Behind a switch. Android asks what to share |
| Share a window | Not tested | Works | Works on GNOME and KDE Plasma 5. The desktop asks what to share | One app, from Android 15 and on some phones with Android 14, behind the same switch |

[#5](https://github.com/Sinoffate/null9/issues/5) has the details of the Linux tests.
The switch is "Try what is coming in 0.5.0" on the Updates page of test versions.

### Sharing the screen of a phone

Null9 records the screen itself, in `ScreenShare.kt`, and gives the pictures to the media
library as a track. The library's own way never tells the app that Android ended a recording.
It also can't wait for the service that Android has demanded since version 14, which must
start after the person agrees and before the recording. `lib/call/phone_screen.dart` is the
side of the app, and `GatedScreen` holds the pictures back until they are encrypted, as on a
computer.

- `BackgroundService.kt` keeps running during a share, with the notification that Android
  wants. It holds the microphone too, or the person would go silent as soon as they opened
  the app that they want to show.
- The share ends when the screen turns off. Newer versions of Android do that by themselves,
  and on older ones the app does, so that nobody shares from a pocket.
- The sound of other apps is not shared. Android needs a second recorder for that, and lets
  each app refuse.

## Push to talk

`packages/global_keys/` tells the app whether the talk key is held, also while a game is in
front. `lib/voice_input/` uses that, or how loud someone is, to open their microphone in a
call. People choose in the settings, under "Voice and sound" and "Hotkeys". A phone has no
key to hold, so the call has a large button there. It closes the microphone when the finger
lifts, the call reconnects, or anything else takes its place.

| | Windows | Linux, X11 | Linux, Wayland |
| --- | --- | --- | --- |
| Keyboard key | Works | Works | GNOME and KDE, with the limits below |
| Mouse side button | Works | Works | No. The desktop's shortcut service has no mouse buttons |
| Ctrl, Shift, Alt or a lock key by itself | Works | Works | No |

`lib/game_settings/` can use another talk key, way of talking and volumes while a game runs. It
has [rules](../docs/security-model.md#settings-for-each-game). It stands on the
page "Games", with the switch "Try what comes after 0.5.0".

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

### Hotkeys

The same package tells when a hotkey is pressed. `lib/hotkeys/` has the actions, the choices
and the settings page. `home_screen.dart` does what a hotkey asks for, through the same
`CallActions` as the buttons in `call_bar.dart`, so a hotkey can never do more than its button.

- Mute, deafen, leave and share work during a call, also while another app is in front. They
  have no key in a new app. Changing the channel and search work only in Null9.
- The key for a [screenshot](#screenshots) also works without a call. Null9 watches it only once
  someone chose one, and then does nothing for the other keys outside a call.
- Starting to share brings Null9 to the front, where the person picks what to share. A system
  can refuse that, and then only marks Null9 in its list of windows.
- A press counts once, when the key goes down while exactly the chosen Ctrl, Shift and left
  Alt are held. A key that was already down when the call began or the screen was unlocked
  has to be let go first.
- GNOME does not report the release when Ctrl, Shift or Alt goes up before the key. A quick
  second press then counts up to 150 ms late. Letting go in the moment when GNOME begins to
  repeat the key, after half a second, can count as two presses.
- Keys that type need Ctrl or Alt. Right Alt never counts, because it types characters on
  many keyboards.
- The limits above apply, and one more on X11: with a separate locker such as i3lock, a
  hotkey pressed on the lock screen still works.
- On Wayland, a key that the desktop uses itself never reaches Null9. The talk key and the
  hotkeys go into one request, because KDE forgets the keys that a newer request leaves out.

The package never listens to typing. On Windows and X11 it asks about the chosen keys 100
times a second, and about Ctrl, Shift and Alt when one of them goes down. X11 answers for the whole keyboard at once, so the package reads one bit and
clears the rest. On Wayland the desktop reports only the shortcuts the person agreed to.

### Screenshots

A key, or "Take a screenshot" in the plus beside a message, freezes all screens, and the person
drags over a part. A window opens where they draw on
it, cover what nobody should see, and send it to a channel or save it. This is only there with
the switch "Try what comes after 0.5.0" on. `lib/screenshots/` has all of it, and any picture
that waits in a message can be marked up with the same tools, on Android too.

- Nothing is sent or saved before the person presses a button for it. Until then the picture is
  in memory only.
- The window sends to channels only. Private conversations don't offer it, and after the key in
  one of them no channel is chosen beforehand.
- What someone covers is painted over in the pixels before the file is made. The file holds
  nothing of what was there, and no blur or mosaic, which can be undone.
- `screen_camera.dart` takes the picture:

| System | How | Null9's own windows |
| --- | --- | --- |
| Windows | `native/screenshot/`, also with the right colors on HDR screens | Can be left out |
| Linux, X11 | `linux/runner/screenshots.cc` | Can be left out, except on a desktop without window effects |
| Linux, Wayland | The desktop's own window, where the person also picks the part | The person picks |
| Android | Not there. Phones have a key of their own for it | |

- The key also closes the frozen picture, as Escape does. If another program keeps the mouse or
  the keyboard for about 2 seconds, it closes by itself, and the app says why. On Windows, Null9
  shares the input of the program in front for a moment (`AttachThreadInput`), because Windows
  lets no other program take the keyboard. It reads nothing of what is typed there.
- On Windows, the windows of a screenshot stay out of shared screens and recordings, so that
  nobody sees what is not covered yet. On Linux they are seen, because it has no way for that.
- Marking up a picture during a call keeps the call's buttons and signs at the bottom.
- On Wayland the desktop leaves its picture in a folder. Null9 reads it and removes it.
- Some games in exclusive full screen give a black picture. The app says so and offers to try
  again.

### Being away

`lib/away/` asks someone who was away from a call whether they are still there, and then
moves this device to the server's away channel, muted. Away means that they did not talk and
that nobody used the computer, in any app. `packages/global_keys` reads how long that was,
except on Android:

| System | Where it comes from |
| --- | --- |
| Windows | `GetLastInputInfo`. A game controller does not count |
| Linux, X11 | The screen saver extension, through `libXss` |
| Linux, Wayland with GNOME | The desktop's idle monitor |
| Other Wayland desktops | Nothing says it, so nobody is moved |
| Android | `ScreenOffTime.kt`: how long the screen has been off. Nothing while it is on |

It is only a length of time. It is read once someone has been quiet for long enough, compared,
and dropped. **Never send, log or keep it**, or anything that follows from it. When nothing
answers, the person counts as there.

The app never waits less than 5 minutes, even if the server says so. Otherwise a dishonest
server could see from the moves, almost at once, who is at their computer.

On Android the question is a notification while Null9 is not on screen. Turning on the screen
answers it. While notifications are off nobody is moved, because nothing could ask them
first.

## Where things are

- `lib/theme/` turns the few choices in a `Look` into every colour and size. No screen has
  colours of its own, apart from the squares with people's initials and the interfaces that are
  a picture of something. Text stays readable whatever the look asks for.
  `backdrop.dart` draws the scene behind the messages. It may use only the two colours that
  the palette made for it, and a test reads every dot of every scene. A picture of someone's
  own (`theme_picture.dart`) lies under the background colour, for the same reason.
  A person can have a theme for the day and one for the night. `day_changer.dart` decides when
  to go from one to the other, and never does it while they type or have a menu open. Draw with
  `Settings.shownLook`, which is the theme of now. `Settings.look` is the one they had before.
  `screens/day_themes.dart` is where they choose them.
- `lib/theme/reading.dart` has the space and the font that make text easier to read for one person.
  They come from `Settings.reading` and never from a theme. `ReadingScope` gives them to
  messages, or to all text with "the whole app". Anything that measures text itself has to
  use `ReadingScope.spaced`, and a font is asked from `palette.font` or `SceneFont`, not written
  down or kept in a `static final`, because it can change. `palette.buttonFont` is for small
  buttons that do not take the letters of the command line. A part whose size depends on its
  text asks `ReadingScope.room`, not the text scale alone.
- `lib/own_login/` signs people in with [the host's own login service](../docs/own-login.md), through
  the system's browser. `way_back.dart` waits for the answer, on a port that only this computer reaches.
  Tests have a browser of their own.
- `lib/interfaces/` has the other ways to lay out the whole app
  ([rules](../docs/design/main-screens.md#other-interfaces)). `scene_people.dart` and
  `text_channels.dart` say who and what a scene shows, so that no scene leaves out a warning.
- `lib/api/` talks to the Null9 server. Only `http_null9_api.dart` and `live_updates.dart`
  use the network.
- `lib/state/` holds what the app knows. `Session` applies live updates, and `Timeline`
  holds the messages of one channel or thread and sends each message once.
- `lib/activity/` finds the game that someone plays, if they want others to see it, and hears
  from games what goes on in them. `game_sharing.dart` puts it together.
- `lib/games_in_common/` finds the [games that a group has in common](../docs/games-in-common.md).
  `my_games.dart` puts together what a person has and what they share. Only `steam.dart` contacts
  Steam.
- `lib/game_shelf/` has the [game shelf](../docs/server-api.md#game-shelf). `Shelves` keeps what this person can see, and
  drops at once what they can't see any more. Nothing there may hint at the rest. `SectionDrafts` keeps
  a text that was not saved, without addresses and passwords. Show one of those only with `CoveredField`.
  `SectionWorks` holds the sections that someone writes now, in memory. Open a window for editors with
  `showShelfWindow`, so that it closes when they may not edit any more.
- `lib/screens/` has the screens. To add a page to the settings, add it to its
  heading in `settingsHeadings` in `settings_view.dart`. Which heading that is, and what may
  stand above the channels, is in [where things go](../docs/design/where-things-go.md).
  `temporary_channel.dart` has all of what a temporary channel shows.
- `lib/state/settings.dart` keeps what a person chose on this device, in one file that is
  not encrypted. Another part can keep a small choice there with `setChoice`, but nothing
  secret.
- `lib/call/call_service.dart` is the only thing the screens know about calls.
  `livekit_call_service.dart` and `call_encryption.dart` are the only files that use
  LiveKit. While nothing of the app can be seen, the service lets pictures rest. On a phone it then also asks
  less often who is talking. Something that isn't drawn but needs to know that at once calls `setFollowsVoices`.
- `lib/call/keys/` is generated, and calls the Rust library in `call-keys/`. Load that with
  `call_key_library.dart`. `key_agreement.dart` agrees on keys through the Null9 server,
  `media_keys.dart` hands them to LiveKit at the right moment, and `readable.dart` notices
  sound that cannot be decrypted. `call_key_link.dart` joins these for one call.
  `people_in_call.dart` says who is who, by the keys that each sound uses.
  `microphone_access.dart` asks the system whether Null9 may use the microphone. On Windows,
  `windows_microphone.dart` opens it for a moment to find out.
- `lib/call/stream_sender.dart` sends a stream, over a connection of its own that is not part
  of any call. `lib/state/streams.dart` knows the streams of each server and tells it about
  ours. The chat of a stream is a thread, so `timeline.dart` holds it.
- `lib/streamer_mode/` knows when others can see the screen. Whatever shows an address, an
  invite or a code asks `StreamerScope` or sits in a `Covered`, and whatever pops up with
  words of other people asks `StreamerMode.holdsBack`.
- `lib/pause_card/` has the pause card over one's own share or stream. `CardDesign` draws it and `PauseCard` puts it up. The
  [share part](share_part/README.md) lays it over the picture and says once viewers see nothing else. What the app
  captures itself can't carry it, so there the picture stops and viewers see "Paused". Say "covered" only for `Covering.isDone`.
  Whatever keeps pictures of a share for its viewers has to empty them while `WatchedShare.isPausedBySharer` is true, and needs a
  sign of its own for the card of the share part, which looks like any picture.
- `lib/zoom/` enlarges one's own share for viewers, around the mouse. `ShareZoom` follows the button and the key, and the
  [share part](share_part/README.md#the-zoom) does it. It is off where `CallService.canZoom` says so.
- `lib/screen_part/` is for sharing only [a part of a screen](share_part/README.md#a-part-of-the-screen). `PartPage` has the
  frame, and `ShareFrame` keeps the pause card up while the frame moves or after the screen has changed. Whoever takes
  the card away has to go through `PauseCard.uncover`, which refuses meanwhile. `ScreenPart` in `lib/call/` is the part itself.
  Nothing may share the whole screen in its place, so a share with `pickPart` fails where the share part can't do it.
- `lib/covering_apps/` has the [apps that cover a shared screen](share_part/README.md#apps-that-cover-the-screen), on Windows.
  `AppList` keeps them in the settings of this device, and nothing may log, copy, sync or send it. `AppCover` tells the share part
  about them and puts the pause card up. Whatever has a reason to keep the card there adds it with `PauseCard.stayWhile`. With a
  list, a whole screen is shared by the share part or not at all.
- `lib/start/` is where Null9 goes when the person starts it. `start_choice.dart` keeps the choice
  on this device and tells a start by the person from one by a link, a notification or an update.
  `Starter` opens the channel or joins its call once. It joins only through `Session.joinMuted`.
- `lib/cameras/` has the cameras in calls: the window with the own picture, the tiles and the
  settings. `camera_choices.dart` hides all of it while `Session.callCameraLimits` is null. A tile
  that is not built receives nothing, so `camera_room.dart` builds only what is on screen.
  `lib/call/cameras.dart` is the only thing it knows about sending and receiving.
- `lib/stream_log/` has how one's own streams went. `StreamLog` listens to the stream that runs,
  `StreamCount` holds who watches until it ends, and only a `StreamSummary` is kept. Nothing in
  there may be sent or logged.
- `lib/stream_details/` shows what `lib/call/stream_details.dart` measures about a stream, and
  `lib/call/call_details.dart` about the voice of a call.
- `lib/move_in/` copies channels and roles from Discord or TeamSpeak. See
  [Moving in](../docs/moving-in.md). It must never log or keep a key.
- `lib/ready_made/` has the lists that a new server can start with. See
  [Ready-made servers](../docs/ready-made-servers.md).
- `lib/ui/` has the test client's screens. The app reuses its share window and device
  menus.
- `lib/incidents/` has all about something that broke: the window that opens it, "Broken now", the timeline and the
  write-up. `write_up_draft.dart` posts in steps: the message, then the tasks, then the end. Each has
  an id of its own, so trying again makes nothing twice. The line, the entries and the write-up are typed by
  people, so show them as plain text or through `lib/message_body/`.
- `lib/whiteboard/` is a board that several people draw on. `BoardController` shows what this
  person did at once, and ends up with the order that the server gives. `CallBoard` has the one
  that is open in the call, with a single connection for every place that shows it, and
  `KeptBoardList` those that were kept in a voice channel. The server can read a board, so
  nothing here may call it encrypted.
- `lib/message_body/` draws the text of a message with its formatting. `web_link.dart`
  decides which links may be opened.
- `lib/files/` shows, saves and sends the files that people share. Open pictures only with
  `shared_picture.dart`, which checks their size first. `outgoing_file.dart` takes place,
  time and camera out of photos before they are sent, or has the person decide. Show the
  content of a text file only through `shown_text.dart`, which marks signs that hide or turn text.
- `lib/theme_sharing/` shows a theme that someone shared, posts one in a channel, and has
  the list of a server's themes.
- `lib/sound_packs/` reads and writes sets of the app's own sounds, and has their
  screens. `AppSounds` is the section in the settings.
- `lib/shared_saves/` unpacks a save game that someone else shared, with `unpackSave`. No screen
  uses it yet. Read the rules in the [security model](../docs/security-model.md#shared-saves) first.
- `lib/mods/` reads which mods a game has on this computer, so far with `readMinecraftMods`,
  `readFactorioMods`, `readTerrariaMods` and `readValheimMods`. Nothing uses it yet. Mods are strangers' files, so read the rules in the
  [security model](../docs/security-model.md#lists-of-mods) first.
- `lib/two_factor/` turns two-factor sign-in on and off, and draws the QR code for it.
  `device_proof.dart` lets the person choose between a security key and a smart card.
- `lib/security_keys/` asks a security key to sign something. `key_order.dart` decides for
  which server, and is the only thing that stops a harmful server from using someone's key
  for another one. Each system has a file of its own that talks to the key.
- `lib/certificates/` does the same for certificates on smart cards. `card_order.dart` builds
  what a card signs, and `certificate.dart` reads just enough of a certificate to find its
  public key and its names. Under Linux, the tests sign with SoftHSM, a card in software, if
  `softhsm2` and `opensc` are installed.
- `lib/profiles/` has the profile window and the pictures that people choose. The app draws a
  picked file again as a PNG of its own, and opens nothing that `picture_format.dart` does
  not pass, whatever the server sends. `PersonPicture` shows someone's picture. Where people
  check who someone is, use the plain `Avatar`, because anyone can copy a picture.
- `lib/direct/` has the screens for private messages. They know nothing of keys, storing or
  sending: `direct_messages.dart` is all that they ask for, and `test/direct/fake_direct.dart`
  stands in for it. `AppModel` gets the real one as `makeDirect`. Without it, or with the
  switch for 0.5.0 off, nothing about private messages shows. The real one is
  `synced_direct.dart`: it talks to the server through `direct_api.dart`, and leaves keys,
  sealing and storing to `call-keys/messages/`. `direct_storage.dart` says where each account
  has its sealed file, whose key is in the system's key store. Signing out deletes both, also
  with the switch off. If the server ends the sign-in, both stay.
- `lib/reactions/` has the reactions under a message and the emoji to choose from.
- `lib/rounds/` has what the people in a call do together, so far the ready check. The server has
  the round, and `call_rounds.dart` follows it. A new kind of round goes there too.
- `lib/voice_input/` has the microphone choices and decides when the microphone opens. When
  the microphone in use is unplugged during a call, it mutes the person before it uses
  another one. With push to talk, that one opens with the next press, not with a key that is
  still held. It looks every 2 seconds, because Linux does not say when devices change.
- `lib/direct_connection/` connects to a device of someone else without the server in between, as in
  [direct connections](../docs/direct-connections.md). Starting one shows our internet
  address, so whoever does that has to check first that the person allows it. For private messages,
  `lib/direct/direct_links.dart` does that, and knows which device has which message.
  `direct_files.dart` keeps files on the device and gives them to the others.
- `lib/call/steady_recording.dart` keeps WebRTC recording while the microphone of a call is
  closed, so that a voice can open it again.
- `lib/call/microphone_use.dart` lets the strong noise remover rest while no microphone is
  open. Everything that comes out of the microphone is silence meanwhile. A `GatedMicrophone`
  wakes it by itself. Anything else that opens a microphone has to do so first.
- `lib/call/even_voices.dart` brings loud and quiet voices closer together, and
  `lib/call/microphone_trouble.dart` notices a microphone that is too quiet or distorted. Both
  only count, as [voice settings](../docs/voice-settings.md#even-voices) describes. The second
  gets its numbers from `packages/voice_cleaner/`, which listens only while `MicrophoneUse`
  knows of an open microphone.
- `lib/call/system_microphone.dart` finds the microphone that the system would use, and lists
  it first. Without it, a call on Windows opens the first one that the media library lists,
  whatever the person set in Windows.
- `lib/sounds/` plays the sounds for muting, deafening, joining and leaving, past
  the call and to the person only.
  `tones.dart` works out the built-in ones, so there are no sound files. People can pick
  another one or a WAV file of their own for each, which `own_sounds.dart` copies into the
  app's folder on that device. Those for muting and deafening can't be made silent alone, because hearing "mute" but not
  "unmute" would mislead. Phones have none.
- `packages/voice_cleaner/` takes noise out of the microphone on Windows and Linux, before
  anything is encoded or encrypted. `lib/call/noise_removal.dart` decides when it runs and when
  WebRTC's own suppressor does. Run its tests from its own folder.
- `packages/voice_effects/` makes a voice higher, lower, or like a radio or a robot. The app does
  not use it yet. Once an effect is on, a mistake in it causes silence, never the person's own voice.
- `native/youtube/` and `youtube/page.html` show [YouTube's player](native/youtube/README.md) over a part of
  the app. Under Linux this needs `libwebkit2gtk-4.1-dev` to build.
- `packages/camera_background/` blurs what is behind a person on Windows and Linux, or makes it one
  color. `native/guard.h` stands in the media library between the camera and everything else, and
  `rust/effect/` decides what comes out. The [rules](../docs/cameras.md#what-is-behind-a-person) say what
  must never happen. `GatedCamera` in `lib/call/gated_tracks.dart` puts it there: open no camera in
  another way. Run its tests from its own folder.
- `packages/speech/` turns text into sound with the voices of Windows or the phone, and never
  over a network. Whoever asks for the sound decides where it plays. On Linux it has one voice
  of its own, Flite, which speaks only English and leaves out other alphabets. `words.rs`
  turns numbers and signs into words before Flite sees them.
- `lib/terminal/` has [shared terminals](../docs/shared-terminal.md). `terminal_part.dart` talks to the
  [program](terminal_part/README.md) that runs the shell, and `own_terminal.dart` decides what of it
  others may see. `terminal_sender.dart` and `watched_terminal.dart` are the two ends of the way
  through the server, and `terminals.dart` holds them together. `terminal_text.dart` draws the rows.
  It must draw every color exactly as it comes, because hidden text was found by comparing them.
  Nothing there may ever send what a viewer types.
- `lib/type_to_talk/` has the box for lines that such a voice reads out in a call. It sends them
  with the soundboard's track, and takes turns with it. The text must never get into a log, a
  file or an error.
- `lib/hotkeys/` has the hotkeys and their settings page.
- `packages/global_keys/` watches the talk key and the hotkeys, and knows nothing about
  calls.
- `lib/counters/` has the [counters](../docs/server-api.md#counters) of a channel: a sign and a list
  for them, their hotkeys, the text file for OBS and the one at the corner of a stream. A press sends
  a step, never a number, and a number shows only once the server tells it.
- `lib/screenshots/` takes and marks up [screenshots](#screenshots). `packages/screenshot/` cuts
  and covers pixels, and asks a Wayland desktop for a picture.
- `lib/notifications/` decides what to notify about. `notifier.dart` alone
  decides whether one may show. A notification about a private message
  never has its text. `desktop_notices.dart` is the only file
  there that uses the system's notifications on a computer. `phone.dart` does it for
  Android, with the Kotlin code in `android/app/src/main/kotlin/`.
- `lib/voice_widgets/` keeps the widget with voice channels on an Android home screen up to date.
  `VoiceWidgets.kt` draws it, and `ChooseChannelsActivity.kt` is where people choose the channels.
- `lib/events/` has what people plan to do together: the page, the window to plan something, and
  its notifications. Live updates have events too, which are something else.
- `lib/game_votes/` has the vote on a game night: the card in a channel, the window to start one, and
  its notifications. `lib/polls/poll_parts.dart` has what the card shares with a poll.
- `lib/game_servers/` shows the group's game servers and asks for their restart. `game_address.dart` alone decides which address
  may go to Steam or the clipboard.
- `lib/read_aloud/` reads new messages out loud. `spoken_text.dart` decides what a voice says for
  a message, and `read_aloud.dart` when. The voices are in `packages/speech/`.
- `lib/picture_words/` reads the words in a picture, with the locked program in
  [words_part](words_part/README.md). Nothing in the app asks for them yet. That comes with
  [#911](https://github.com/Sinoffate/null9/issues/911).
- `lib/updates/` has the Updates page.
- `lib/ui/tv.dart` makes the arrows and the middle button of a TV's remote work, keeps its screen on, and draws a
  frame around what has the focus. That is only for Android devices that say they are a TV.
- `icon/` has the app icon.

## Theme files

A theme is a JSON file of at most 64 KB, or 1 MB with a picture. "Share as a file" and "Post in a channel" write one
that ends in `.null9theme`:

```json
{
  "null9_theme": 1,
  "name": "Night train",
  "colors": {
    "list": "#241a33",
    "background": "#17131f",
    "text": "#f1ebf7",
    "accent": "#ff9ecb"
  },
  "layout": {
    "side": "left",
    "spacing": "roomy",
    "corners": "round",
    "text_size": "medium"
  }
}
```

Themes come from strangers, so `lib/theme/theme_file.dart` refuses a file with anything
missing, unknown or out of place. A new field needs a new version number.

A theme with a backdrop or with `raised` corners is version 2. A backdrop is one more part:

```json
"backdrop": { "scene": "city", "color": "#d81b60" }
```

`scene` is the name of a drawing in `lib/theme/backdrop.dart`.

A theme with a picture of someone's own is version 3, and always has one in that place:

```json
"backdrop": { "picture": "iVBORw0KGgo..." }
```

`picture` is a PNG in Base64, never an address, and only of the kind that `writeBackdrop` in
`lib/profiles/picture_format.dart` makes. A theme with none of these is still written as version 1, so that older versions of the
app can read it.

The chat shows a file with that ending as a small preview. The ending proves nothing, so a
file that `theme_file.dart` refuses shows as any other file.

## Sound packs

A sound pack is a JSON file of at most 1 MB that ends in `.null9sounds`:

```json
{
  "null9_sounds": 1,
  "name": "Frogs",
  "sounds": { "mute": "AAABAAIA...", "still_there": "AAABAAIA..." }
}
```

- The sounds are `mute`, `unmute`, `deafen`, `undeafen`, `join`, `arrive`, `depart` and
  `still_there`. A pack needs at least one. The built-in sound plays for each that is left out.
- Each is one channel of 16-bit samples in Base64, the low byte first, with 48,000 samples a
  second. One can have 3 seconds, and all of them together have room for about 7.
- Packs come from strangers, so `lib/sound_packs/sound_pack.dart` refuses a file with anything
  unknown or out of place. It is also the only way to get a pack, so every sound in one was
  made quiet enough, and those for the microphone can be heard within half a second.
- `lib/sound_packs/pack_window.dart` is the only place where someone can start to use a pack. The
  chat, the list of a server and "Open a file" all lead there, and nothing plays before the
  person asks for it.
- The screens show only with the switch "Try what comes after 0.5.0". Once that goes, say in
  `lib/permissions/names.dart` that "Share themes" and "Remove themes" also cover sound packs,
  and in `lib/files/file_settings.dart` that packs load like pictures.

## Patch notes

[CHANGELOG.md](CHANGELOG.md) ships inside the app, so its Updates page shows the notes
without a network. Add a line there, in plain words, with every change that people will
notice. The top entry is the installed version, and a test fails if it differs from
`pubspec.yaml`.

"Check for updates" reads this repository's published GitHub releases. The same check
runs when the app starts, at most once a day, for people who said yes to it. For the app to see a release:

- The tag is the version alone, such as `0.3.0`, without a `v`.
- It is not marked as a draft or a prerelease.
- Its description is that version's entry from the changelog. The app shows headings,
  lists and paragraphs, and leaves any other formatting as typed.

On Windows and Linux, the app installs updates itself if it was installed with our
installer or the archive's `install.sh`. On Android, it hands them to Android's own
installer. All of them need the public keys in `release-keys/`.
[Decision 0006](../docs/decisions/0006-signed-updates.md) says how.

## Check a change

```sh
dart format --output=none --set-exit-if-changed .
flutter analyze
flutter test
```

The talk key and the hotkeys have tests of their own, in `packages/global_keys`:

```sh
dart test
# These press real keys, so use a machine nobody is working on.
NULL9_TEST_X11=1 xvfb-run -a dart test
```

To try a key by hand, also on Wayland, run `dart run example/watch.dart f9 ctrl+shift+m`
there.

Screenshots have a test that takes real ones, on Windows and on Linux with X11. It lays a window
over all screens for a moment. On Windows it also opens Notepad, and checks that the window gets
the keyboard from it:

```sh
flutter test integration_test/screenshots_test.dart -d linux
```

These sounds have a test that plays them, where PulseAudio runs:

```sh
NULL9_TEST_PULSE=1 flutter test test/sounds
```

`call_test.dart`, `voice_input_test.dart`, `unplugged_test.dart`, `resting_test.dart` and
`microphone_test_test.dart` in `integration_test/` use real sound. They need a desktop on X11 with `xdotool`, PulseAudio's
`pactl`, speakers, a local media server, and a microphone that hears someone talk without
long pauses. A virtual microphone works. Play one long stream into it, not a file in a loop.
PulseAudio goes silent for up to 2 seconds when someone opens a virtual microphone again
while `paplay` plays into it, and then tests fail for no reason:

```sh
pactl load-module module-null-sink sink_name=voice
pactl set-default-source voice.monitor
# speech.raw is a recording in 16 bits, mono, 48 kHz, without a header.
while :; do cat speech.raw; done |
  pacat -d voice --raw --rate=48000 --channels=1 --format=s16le --latency-msec=30
```

Start the media server in another terminal:

```sh
livekit-server --dev --bind 127.0.0.1
```

Then, in a third one:

```sh
token() {
  livekit-server --keys "devkey: secret" create-join-token \
    --room test --identity "$1" | sed -n 's/^Token: *//p'
}
export NULL9_TEST_SERVER=ws://127.0.0.1:7880
export NULL9_TEST_TOKEN_A=$(token ana) NULL9_TEST_TOKEN_B=$(token ben)
flutter test integration_test/call_test.dart -d linux
```

These tests need a real [Null9 server](../docs/server-api.md) with `NULL9_CALL_SIGNING_KEY`
set. Use one made for this, because they leave accounts behind. Create the account `ann`
with `null9-server create-admin ann` first.

- `key_agreement_test.dart` only agrees on call keys, and needs no media server.
- `watch_agreement_test.dart` agrees on the keys of shares, for people in the call and outside
  it. It needs the media server of `private_call_test.dart`, but no sound. All of it signs up
  18 people, and a Null9 server allows 20 at once and then one a minute.
- `allowed_codecs_test.dart` checks that the media library offers and accepts only what calls
  encrypt. It needs no server.
- `private_call_test.dart` holds whole calls. It also needs what `call_test.dart` needs,
  with a media server that shares its key and secret with the Null9 server.
- `watch_share_test.dart` shares and watches with real pictures, in the call and outside it.
  It needs the same as `private_call_test.dart`, and a screen of 1920 by 1080 with something
  that moves. All of it signs up more people than a Null9 server allows at once, so parts of
  it wait. With `NULL9_SHARE_PART`, it shares from the [share part](share_part/README.md) too.
- `stream_speaker_test.dart` plays a soundboard on another speaker than the voices, and records both
  speakers. It needs the same as `private_call_test.dart` and `parec`, and nothing else may play
  meanwhile.
- `stream_test.dart` streams without joining voice, with and without sound, and joins and
  leaves voice meanwhile. It needs the same as `watch_share_test.dart`.
- `stream_went_test.dart` streams for a while and looks at what the app says about it afterwards.
  It needs the same. With `NULL9_TEST_SLOW`, the connection gets slow meanwhile. That names a
  command that makes the way to the media server slow when it gets `on`, and fast again with `off`.
- `read_aloud_test.dart` looks for the voice that reads messages in the microphone, share and
  recording of a real call. It needs the same as `watch_share_test.dart`, `parec` and `ffmpeg`, and
  nothing else may play meanwhile.
- `cameras_test.dart` turns cameras on and off in calls, with a screen in place of the camera, and
  looks for clear pictures of what is behind a person. It needs the same as `watch_share_test.dart`.
- `viewer_voice_test.dart` lets those who only watch hear the person who shares. It needs the
  same and PulseAudio, and nothing else may play meanwhile.
- `places_test.dart` puts people on the left and right and listens to the speaker. It needs the
  same as `private_call_test.dart`, PulseAudio with `parec`, and `ffmpeg`.
- `watch_delay_test.dart` needs the same. It measures how long a viewer waits for the
  picture, and what the others notice. `NULL9_TEST_LOSS=0.05` also makes one viewer lose 5% of
  the packets, which needs root and `iptables`.
- `own_preview_test.dart` looks at the preview of one's own stream and share on the app's
  screens. It needs the same as `watch_share_test.dart`, and X11 or Windows with a window
  manager. `NULL9_TEST_HOLD=5` keeps each picture there for 5 seconds.
- `terminal_test.dart` shares a terminal with a real shell and reads it on other devices. It needs the
  media server of `private_call_test.dart`, but no sound, and the [terminal part](terminal_part/README.md) in
  `NULL9_TERMINAL_PART`. That refuses to run as root. There, name a script that starts
  `made_up_shell usual` from its examples. All of it signs up 21 people, so parts of it wait.
  `NULL9_TEST_FLOOD=600` lets a program print without end for 10 minutes instead of 20 seconds, and
  `NULL9_TEST_AWAY=300` takes a viewer's connection away for 5 minutes instead of 15 seconds.
- `terminal_window_test.dart` does the same on the app's own screens, with a real window and keyboard. It
  needs the same as `terminal_test.dart`, X11 with a window manager and `xdotool`. The app takes the
  terminal part only from its own folder, so build that first, and don't run this as root.
- `obs_stream_test.dart` streams from a real OBS. It needs the same as `private_call_test.dart`, the
  [share part](share_part/README.md) itself in `NULL9_SHARE_PART`, and an OBS with a scene that
  moves and makes sound. `NULL9_TEST_OBS` names a script that starts it streaming and ends it when
  the script ends, and `NULL9_TEST_OBS_TOKEN` is the token that is set in it.
- `even_voices_test.dart` has a loud and a quiet person in a call, then night voice, also with places, and
  then a bad microphone. It needs the same and PulseAudio with `parec`, but no microphone. The people who talk are copies of the program,
  so build it first:

  ```sh
  flutter build linux --debug -t integration_test/even_voices_test.dart
  cp -r build/linux/x64/debug/bundle /tmp/talker
  export NULL9_TEST_PROGRAM=/tmp/talker/null9
  ```

  The voices start 12 dB apart only if PulseAudio runs without its usual extra modules:

  ```sh
  pulseaudio --start --exit-idle-time=-1 -n -L module-native-protocol-unix \
    -L "module-null-sink sink_name=auto_null rate=48000"
  ```

- `phone_share_test.dart` shares the screen of an Android phone or emulator. Start it with
  `python3 integration_test/phone_share.py <folder for screenshots>`, which also presses what
  a person would. It needs `adb`, the two tokens of `call_test.dart`, a phone set to
  English and `adb reverse tcp:7880 tcp:7880`.
- `ready_check_test.dart` asks whether everyone is ready, and answers with a key. It needs the same as
  `private_call_test.dart`, X11 with a window manager, and `xdotool`.
- `voice_screens_test.dart` sets up push to talk on the app's screens and uses it in a call.
  It needs the same.

```sh
export NULL9_SERVER=127.0.0.1:8080 NULL9_PASSWORD="the password of ann"
flutter test integration_test/private_call_test.dart -d linux
```

`placed_voice_test.dart` places a voice that the app sends to itself. On Windows and Linux it needs
speakers with two channels, or virtual ones, but no server. It also runs on an Android phone or emulator,
and waits there until `adb shell pm grant io.github.sinoffate.null9 android.permission.RECORD_AUDIO` allows
the microphone. Run it after each new version of `flutter_webrtc` or the media library.

`direct_connection_test.dart` connects two devices in one program. It needs no server and no sound, and has two
tests of its own that cut the network, as below.

`cameras_load.dart` is no test. It measures what 5 and 10 cameras of others cost the app, and
prints a line for each. Two copies of it run at once, on screens of their own.
It needs what `cameras_test.dart` needs, with a new Null9 server for each run.

```sh
flutter build linux --release -t integration_test/cameras_load.dart
export NULL9_LOAD_FOLDER=$(mktemp -d)
program=build/linux/x64/release/bundle/null9
NULL9_LOAD_SENDS=1 xvfb-run -a -s "-screen 0 640x360x24" $program &
xvfb-run -a -s "-screen 0 1280x720x24" $program
```

`shares_load.dart` does the same for 4 and 15 shares of a screen, then for 15 of which one row or
none is on the screen. Give the people who share a small one with something that moves, because
15 large ones are too much to encode on one machine. On 4 cores without a graphics card, 480 by 270
arrives at full speed, and 960 by 540 doesn't.

Two of the tests in `private_call_test.dart` cut the network for a while. They run only when
`NULL9_TEST_CUT` names a way to do that, which needs root and `iptables`. Give the media server
the setting that ours has, but not `--node-ip 127.0.0.1`: it doesn't listen there, so
[calls take longer to return](../docs/voice-settings.md#after-a-network-cut).

```sh
livekit-server --dev --bind 127.0.0.1 --config-body 'rtc: {allow_tcp_fallback: false}'
export NULL9_TEST_CUT="sudo -n integration_test/cut_network.sh"
```

`integration_test/stream_windows_test.dart` opens a stream in real windows, on Windows or on
Linux with X11. It needs a sound system, but no server. A virtual screen also needs a window
manager, such as openbox, or no window can fill the screen. The windows for streams in
`windows/runner` use two functions that Flutter does not document yet. Run this test on
Windows after every change of the Flutter version. Run `integration_test/hidden_window_test.dart`
then too. It minimizes and hides real windows and needs nothing else. It finds out whether the
app knows that nobody can see it, because pictures rest then.

The runners remember where the app's window was (`window_memory` in `linux/runner` and
`windows/runner`), in the registry on Windows and in `window.ini` beside the settings on Linux.
`native/window_place.h` decides where it goes if its monitor is gone, and has a small test:

```sh
c++ -std=c++14 native/test/window_place_test.cpp -o /tmp/window_place_test
/tmp/window_place_test
```

`native/placed_voice.h` moves the voice of someone to the left or right, and has one too:

```sh
c++ -std=c++14 native/test/placed_voice_test.cpp -o /tmp/placed_voice_test
/tmp/placed_voice_test
```

The runners flash the window on the taskbar when someone is poked (`flash` in
`linux/runner/my_application.cc` and `windows/runner/flutter_window.cpp`). Under Wayland that
does nothing.

The runners also hide the window in the tray (`tray` in `linux/runner` and `windows/runner`).
On Linux they speak the StatusNotifierItem protocol over the session bus. GNOME needs an
extension for that, which Ubuntu has. Where there is no tray, minimizing and closing do
what they always did. Starting the app while it is hidden brings that window back, instead of a
second copy. While a camera is on, the menu of the icon says "Others see you" and has "Stop
camera". `linux/runner/tray.png` is `icon/null9-small.svg` at 96 px.

`integration_test/sound_check_test.dart` lets someone hear themselves back, with real sound. It
needs a Null9 server with its own media server, PulseAudio, and an account named `ann` that may make
servers:

```sh
export NULL9_SERVER=127.0.0.1:8080
export NULL9_PASSWORD="the password of ann"
flutter test integration_test/sound_check_test.dart -d linux
```

One of its tests needs a connection that loses packets. This throws away 5 of 100 on the way to the
media server on this machine, as root, and goes on until the last line:

```sh
rule="INPUT -i lo -p udp --dport 7882 -m statistic --mode random --probability 0.05 -j DROP"
iptables -I $rule
NULL9_TEST_LOSS=1 flutter test integration_test/sound_check_test.dart -d linux
iptables -D $rule
```

`stream_echo.dart` is no test. It measures on Linux how much of a stream comes back to the one
who plays it, when the speaker for streams is next to the microphone. It runs twice at the same
time, because two people in one program would share one echo removal. PulseAudio has to run at
48 kHz. At 44.1 kHz these made-up speakers are 0.2% too fast, which no real one is.

```sh
flutter build linux --debug -t integration_test/stream_echo.dart
for name in voices streams player; do
  pactl load-module module-null-sink sink_name=$name sink_properties=device.description=$name
done
pactl load-module module-remap-source master=streams.monitor source_name=microphone
export NULL9_SERVER=127.0.0.1:8080 NULL9_PASSWORD="the password of ann"
export NULL9_ECHO_FOLDER=$(mktemp -d)
app=build/linux/x64/debug/bundle/null9
NULL9_ECHO_PLAYS=1 PULSE_SINK=player PULSE_SOURCE=player.monitor $app &
NULL9_ECHO_STREAMS=streams PULSE_SINK=voices PULSE_SOURCE=microphone $app &
parec -d player.monitor --file-format=wav came_back.wav
```

`came_back.wav` is what came back. Without `NULL9_ECHO_STREAMS`, and with the microphone at
`voices.monitor`, it is the same with one speaker for everything.

`integration_test/server_test.dart` signs in, chats and answers in a thread through a real
[Null9 server](../docs/server-api.md#running-it). It makes a new server and account each
time, so use a database that you can throw away. It needs a system key store and an
account named `ann` made with `create-admin`:

```sh
export NULL9_TEST_API=http://127.0.0.1:8080
export NULL9_TEST_PASSWORD="the password of ann"
flutter test integration_test/server_test.dart -d linux
```
