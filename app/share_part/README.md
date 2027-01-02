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
| `src/two_sizes.rs` | The smaller of two sizes: its frames, and whether there is room for it |
| `src/checks.rs` | What must be true before a picture may leave |
| `src/cover.rs` | Draws the pause card, and marks which pictures show it |
| `src/apps.rs` | The rules for apps that cover the screen: when pictures rest, and when they go on |
| `src/zoom.rs` | Which part of the picture goes out while the person zooms in |
| `src/recorder/` | What the computer plays, without the app, through [share_sound](../native/share_sound/README.md) |
| `src/capture/` | Pictures of what the person chose |
| `src/capture/linux/` | The same under Wayland, encoded on the graphics card if it can |
| `src/capture/linux/mouse.rs` | Draws the mouse into the picture, where the desktop tells us its place instead |
| `src/capture/windows/` | The same on Windows |
| `src/rebuild.rs` | Rebuilds each frame of a graphics card, with `src/obs/h264.rs`, `src/h265.rs` or `src/av1.rs` |
| `src/previews.rs` | Small pictures for the person who shares, only while the app asks. They never hold up the share |
| `src/process/` | Pipes, the port for OBS, and keeping other programs out of its memory, for each system |
| `src/obs/door.rs` | Reads the web requests from OBS, and refuses all others |
| `src/obs/receiver.rs` | Takes the stream from OBS |
| `src/obs/h264.rs` | Rebuilds each frame from the parts that may leave |
| `src/obs/sound.rs` | Decodes the sound from OBS, and gives it on without a pause |
| `src/obs/measure.rs` | Finds out whether a stream is more than the server allows |
| `patches/` | Our small changes to LiveKit's Rust kit, to its parts `libwebrtc` and `webrtc-sys`, to one file of WebRTC, and to `str0m-rust-crypto` |
| `prepare_kit.py` | Gets them and WebRTC, checks their hashes, and applies the changes |

## Look for new versions

Dependabot can't read this folder, because `Cargo.toml` points at the patched copies in `kit/`,
which are not in the repo. The "Share part" workflow still looks for known vulnerabilities every
Monday and on every change here. Look for newer versions before each release:

```sh
python3 -I prepare_kit.py
cargo update --dry-run --verbose
```

"Updating" lines are new versions that fit, and `cargo update` takes them. "Unchanged" lines with
"available" need a change in `Cargo.toml`, or in a part that uses them. The four patched crates
are not in the list. See their entries in [docs/dependencies.md](../../docs/dependencies.md).

## Build and test it

You need Rust and a LiveKit server for the tests. On Linux you also need clang 21 or newer and
the headers of GLib, PulseAudio and XCB (`libglib2.0-dev libpulse-dev libxcb1-dev`), and on Windows Visual Studio's C++ tools. The two `CC` and
`CXX` below are for Linux only.

```sh
python3 -I prepare_kit.py
export CC=clang-21 CXX=clang++-21
export LIVEKIT_SERVER=/path/to/livekit-server
cargo test
```

The tests start the server themselves and run real calls. Those in `tests/calls.rs` and
`tests/sound.rs` run on Linux only. The latter also need PulseAudio or PipeWire, `pacat`, and a
speaker, which can be a made-up one: `pactl load-module module-null-sink`. All of them use a
program with a made-up picture, `examples/made_up_picture.rs`, because a test can't choose
something in the desktop's window. It can also pretend that a graphics card encodes, and then
fails. `tests/older_server.rs` has a media server that takes nothing newer than H.264. The kit
can't decode H.265, so the tests only see that such a share is sent encrypted. `cargo test --test calls` or any other single file does not build that program again
after a change, so run `cargo build --examples` first.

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

## The pause card

The app can cover a share with a color, and a picture in the middle of it. It draws the words into that
picture itself. Here it is called a cover, because "card" already means the graphics card.

- **From the moment the command arrives, no picture of the screen goes on.** That comes before the
  picture of the cover is read or drawn. `State::change_cover` in `src/share.rs` is the one place for it.
- **Without a graphics card,** the share puts the cover in place of every picture that it gets.
- **With one,** the cover goes into its encoder instead of the screen. Every frame has a mark that says
  what it shows, and since which change. The share only lets frames with the right mark through. So an old
  one can't slip out late. If the card can't draw the cover, the picture stops until the screen is shown
  again.
- **"Covered" is said** once no picture of the screen waits for the processor's encoder any more. That
  takes about 0.2 seconds. If the media library does not confirm it, it is said after a second anyway.
  With a graphics card it is said at once.
- **It does not mean that viewers see the cover already.** Packets from before the command can still wait
  to be sent on a slow connection, or be on their way. So the app must not promise an instant cut.
- **The sound of the computer** is silence meanwhile, unless the person keeps it. The packets go on, so
  they tell nobody whether there would be sound.
- **The preview** shows the cover too, so that the person sees what viewers see.
- It is encrypted like every other picture, and older apps show it. The media server can still guess from
  the small packets that nothing moves.

## The zoom

While the person who shares holds a key, viewers see the part around the mouse twice as large
([#652](https://github.com/Sinoffate/null9/issues/652)). The app sends `{"zoom": true}`, and `false` when they let go.

- **It is made before sending,** so every viewer sees it, and nothing new is encrypted. The size of the
  picture stays the same, and so do the bitrate and the connection.
- **What is under the mouse stays where it is,** and everything else grows away from it. So the part never reaches past
  an edge of what is shared. It grows in 150 ms, and follows the mouse within about 0.2 seconds.
- **Without a mouse it is the middle,** as in a game that takes the mouse for itself. If the mouse disappears while the
  person zooms, the part stays where it is.
- **It is cut out of the picture as it was captured.** If that has more dots than what goes out, the enlarged part is
  sharper.
- **The pause card is never enlarged,** and the zoom never takes it away.
- **Under Wayland,** the desktop then has to give us the mouse's place beside the picture. That can't change
  later, so the share asks for it from the start, if the app says `"may_zoom": true` in `start` and the desktop offers
  it. The share part then draws the mouse itself, also before the first zoom. Without `may_zoom` the desktop draws it as
  before, and `zoom` does nothing. Desktops built on wlroots don't offer it. There the desktop draws the
  mouse as before, and `zoom` does nothing. What each desktop does is in
  [tests/wayland_mouse](../../tests/wayland_mouse/README.md).
- **On Windows,** the graphics card enlarges it. When the processor encodes, `zoom` does nothing.
- **`zooms`** in the answer to `encoders` tells the app whether it can work on this computer.

WebRTC's own file for shares under Wayland goes on showing a mouse that was hidden, and swaps its red and blue. So
`prepare_kit.py` gets that one file, `patches/screencast.patch` corrects it, and the build puts it in the place of the one in
WebRTC's library.

Limits:

- On a GNOME screen set to 200%, the mouse is too large in a shared window whose app doesn't know about the 200%.
- niri with a PipeWire older than 1.4.8 says that it gives the place, and never does. The zoom then shows the middle.
- While you type, some apps hide the mouse. The zoom then stays where it is.

## A part of the screen

The person draws a frame on a picture of their screen, and viewers see only what is inside it
([#935](https://github.com/Sinoffate/null9/issues/935)). The app starts such a share with `"in_part": true`.

- **Nothing goes out before there is a frame.** The share part says how large the screen is, and with `{"look": true}`
  the previews show all of it, once a second. They go to the app only. Then
  `{"area": {"left": 320, "top": 180, "width": 1280, "height": 720, "of": [1920, 1080]}}` lets that part out.
- **Each picture is cut before anything else happens to it.** So no scaling, encoder or preview of what viewers see ever
  has the rest in it. `Scope` in `src/area.rs` decides what may go out. On Windows, `card.cc` copies only
  the part out of the picture on the graphics card. All numbers are even, because two dots share one color.
- **`of` is the size of the screen that the person saw.** If a picture has another size, nothing of it goes out, and the frame
  counts no more, even if the old size comes back. The app hears `resized`. Viewers then see the last picture until the app
  covers the share.
- **The frame only moves while the share is covered.** Otherwise the share ends, because the app is wrong. Pictures that were cut
  before the move are thrown away, however late they come.
- **The zoom stays inside the frame,** and so does the cover.
- **On Windows, a line lies around the part** on the screen itself (`line.cc`). It is outside the part, and takes no clicks.
  Under Wayland, no program can place such a line.

`tests/part.rs` looks for dots from outside in what a viewer gets, also while the frame moves and with a slow capture.
`tests/windows.rs` does it with a real screen. A new way to capture has to ask `Scope::within` for each picture.

## Apps that cover the screen

On Windows, nothing of a screen goes out while a window of a chosen app is open on it
([#886](https://github.com/Sinoffate/null9/issues/886)). The app gives the list in `start` as
`"apps": [{"file": "mail.exe", "name": "Mail"}]`, and another one at any time with `{"apps": […]}`. An empty list ends it.

- **Each picture waits for a check after it.** `Guard` in `src/capture/windows/guard.rs` looks at all windows, and listens to
  what Windows tells about them, because some show for less than 20 ms. Only after a clean check does the picture go on to the encoder.
- **After the last sign of an app, pictures rest for one second,** because Windows fades windows out. Then a new capture begins, and
  what the old one still had is thrown away. `Gate` in `src/apps.rs` decides that, and `tests/never_show/` has the numbers behind it.
- **When in doubt, it counts.** That goes for a window whose program Windows doesn't name, one whose place isn't known, and Windows' own
  views, such as Alt+Tab, while a chosen app has a window.
- **If a check fails, nothing goes out** until the app says `"check_again"` and a check is clean for a second.
- **An app is the name of its program's file,** in small or large letters. Many programs move to another folder with each update. A
  program under another name isn't found.
- **All of the screen counts,** also for a share of [a part](#a-part-of-the-screen). A window on another screen doesn't.
- **The app hears** `app_open` with the place in the list (`null` if nobody knows whose window it is), `apps_gone`, and `unchecked`.
  The share part doesn't cover anything by itself: viewers keep the last picture until the app sends the [pause card](#the-pause-card).
- **A sign stands on the shared screen** while the card is out (`sign.cc`). It says which app it is, takes no clicks and no
  focus, and is left out of every capture. Where Windows can't leave it out, it doesn't show.
- **The names go nowhere else:** not into the log, and not into a report.

Under Wayland no program may know which windows are open, so a list there ends the share before it starts.
`tests/apps.rs` looks for a made-up app in what a viewer gets, and `tests/windows.rs` for a real window. A new way to capture on
Windows has to ask `Watch` before each picture goes on.

## The test for covered shares

`tests/covered.rs` looks for leaks of the [pause card](#the-pause-card). It shares a made-up screen from `examples/made_up_screen.rs`,
covers the share, and looks at every picture that viewers get until it is uncovered. Run it like the
others, on Linux:

```sh
cargo build --examples
cargo test --test covered
```

The made-up screen has a pattern of colors, and each picture has a number. The program writes down when
it gave which one to the share part. A viewer must not get:

- a picture that was given after the share was covered, whenever it arrives,
- one from before that takes longer than the slowest in the two seconds before, and 50 ms. More than
  200 ms is never allowed,
- any picture of the screen, if the viewer came while it was covered,
- anything of the pattern in a twelfth of the picture, even if it is faint.

It does this with pictures that the processor encodes, and with those of a made-up graphics card. In
the meantime a viewer comes, the key, connection or size changes, or the card fails. A slow capture
gives old pictures late. `finds_a_leak` uncovers the share without telling the test, which must notice.

Viewers must also get pictures of the pause card, because a share that just stops would pass
otherwise. The pause card in the test has one color. A colorful one could look like a faint pattern.

`shows_nothing_of_an_enlarged_screen` holds and lets go of the key for the [zoom](#the-zoom) meanwhile.

The test can't cover these, so each needs a check of its own:

- Shares that the app captures itself, under X11 and on Windows without a graphics card encoder.
- What a real capture and a real graphics card do, on Linux and Windows. The made-up one has a clip of the
  pause card. `tests/windows.rs` covers a real window, with Windows' own encoder.
- H.265 and AV1. The made-up card gives only H.264 here.
- Sound, which `tests/sound.rs` checks, and streams from OBS, which have no pause card.

`tests/covered/screen.h264` is what the made-up card gives. After a change to `pattern.rs`, make it
again with FFmpeg, and then the smaller ones below:

```sh
target/debug/examples/made_up_screen draw 300 | ffmpeg -y -f rawvideo -pix_fmt yuv420p \
  -s 640x360 -r 30 -i - -c:v libx264 -profile:v high -preset veryslow -crf 18 -g 300 \
  -keyint_min 300 -sc_threshold 0 -bf 0 -threads 1 tests/covered/screen.h264
```

`tests/covered/cover.h264` is made in the same way, from this input: `-f lavfi -i
color=c=0xC83C3C:s=640x360:r=30:d=1`. The color is `COLOR` in `tests/covered.rs`.

`tests/still_small.av1` is `tests/still.av1` in half the size:

```sh
ffmpeg -y -i tests/still.av1 -vf scale=320:180 -fps_mode passthrough -c:v libsvtav1 -preset 8 \
  -crf 30 -g 9999 -svtav1-params lp=1:pred-struct=1:scd=0 -f obu tests/still_small.av1
```

`screen_small.h264`, `cover_small.h264` and `tests/still_small.h264` are the same in half the size:

```sh
ffmpeg -y -i tests/covered/screen.h264 -vf scale=320:180 -fps_mode passthrough -c:v libx264 \
  -profile:v high -preset veryslow -crf 18 -g 9999 -keyint_min 9999 -sc_threshold 0 -bf 0 \
  -threads 1 tests/covered/screen_small.h264
```

## Encoded on the graphics card

On Windows, a picture stays on the graphics card from the capture until it is encoded
([hdr_share](../native/hdr_share/README.md) captures, [hw_share](../native/hw_share/README.md)
encodes). On Linux, the desktop gives it in the computer's memory, and we hand it to the card
from there. The app can ask for NVENC, for the encoder of an AMD or Intel card, or for the
processor. Without a wish, NVENC comes first. The program says what it really uses.

- If the chosen encoder does not work, the other one is tried, and then the processor, which
  makes VP8. The program has no H.264 encoder of its own.
- The app can also ask for H.265 or AV1 in place of H.264, before a share or during one
  (`format`). If neither encoder makes that, or it fails twice, or the media server does not take
  it, the card makes H.264. A change of the format needs another connection too.
- If the card fails during a share, its encoder starts again once. After that, the processor
  takes over. That needs another track, so the connection ends as if it had broken. The app
  gives a new token, and every check starts from the beginning.
- A card that is busy with a game often finishes two frames at once. They go on at least 4 ms
  apart, because WebRTC drops one of two that come together, and viewers then see nothing new
  until the next key frame.
- **Each frame goes on as soon as it is encoded.** The program waits for the encoder until the next
  picture is due. Some encoders keep a frame until they get the next picture, and then it goes on
  with that one.
- **On Windows, a new picture is encoded as soon as it is there,** up to the number of pictures in a
  second that the app asks for. Before, the program only looked at fixed times.
- **On Windows, a picture that did not change is left out.** For half a second after the last change,
  the card encodes it again and again, which makes it sharper. Then it does so 10 times in a second.
  Less would not do: WebRTC asks for a key frame only when it gets a frame, and someone who starts
  to watch waits for one. The cover of the [pause card](#the-pause-card) counts as a picture that
  does not change. On Linux, the desktop does not tell us whether a picture is new.
- The media library encrypts each frame after the encoder. As with OBS, only the parts go on
  that it encrypts, and the parameter sets.
- On a Windows computer with two graphics cards, it uses the one that the shared screen is connected
  to. If that one lacks the chosen encoder, the next best does it. On Linux, it uses the first card that can encode.
- Pictures with more than 4096 pixels on a side, or more than 4096 x 2304 in all, are made
  smaller, because not every encoder takes more.

### Two sizes

A viewer with a slow connection loses most pictures of a large one. So the app can ask for a
second, smaller size (`light` in `limits`), and the media server gives each viewer the one that
fits. Both are made from the same picture, by two encoders of the same kind on the same card.

- **Only for H.264 and AV1 from a graphics card.** The processor has enough to do with one size, and
  OBS sends one. H.265 waits for a test, because the media library can't play it here.
- **AV1 needs a patch to the kit.** Without it, WebRTC and the media server take both sizes for
  layers of one stream, and only one size arrives.
- **Only if it is clearly smaller:** at most three quarters of the lines that are shared.
- **The large size comes first.** The card gets each picture for it first, and never waits for the
  small one. If the card can't open a second encoder, or it fails, the large size goes on alone.
- **It stops when there is no room.** The program looks at each 10 seconds, but for the first. If
  the card or the connection lost a quarter of the large pictures that were to be encoded, or the connection has less than
  half of the limit and the small size takes a good part of that, the small size stops. Viewers of
  it then get the large one.
- **It does not come back on the same connection.** Nobody has shown yet that no nonce comes back
  with it. The next connection begins with both sizes.
- **A viewer who changes the size needs a key frame,** and WebRTC then asks for one of both.
- The media library gets both frames together, through our patch. The small one of a picture can
  come later than the large one, and then goes along with the next. Each has its own mark for the
  pause card.

In a test with a made-up card at 8 Mbps and three viewers, one got only 3 Mbps from then on. The
other two lost nothing. That one saw the picture stop for 1.5 seconds, and then 30 pictures a
second with 540 lines. With one size, it gets almost nothing.

GitHub's machines have no graphics card. `tests/windows.rs` runs there with Windows' own
encoder in its place: `cargo test --features test_encoder`. Never build the app with that. On
Linux, a unit test encodes on the card if there is one.

## Put it into the app

```sh
cargo build --release
(cd .. && flutter build linux --release) # Or windows.
```

The build of the app puts the program next to the app if it is there. Without it, the app
offers no stream from OBS, and shares no single windows under Wayland. On GitHub, the app builds
do both steps, and fail without the program.

## A new version of the kit

The same goes for `libwebrtc`, `webrtc-sys` and `str0m-rust-crypto`.

1. Change the version in `Cargo.toml`, and the version and hashes in `prepare_kit.py`.
   `WEBRTC_TAG` in the crate `webrtc-sys-build` names the WebRTC version.
2. Make the patch fit again, or find that it is no longer needed.
3. `patches/screencast.patch` is for a file of exactly this WebRTC version. Change `SCREENCAST_URL` and its hash in
   `prepare_kit.py` with it, or the program may crash.
4. Run the tests, and ask a security engineer to review the change.
