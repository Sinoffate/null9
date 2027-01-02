# Blur trial

This tries whether Null9 can blur what is behind a person on their camera, or make it one plain color, for
[#934](https://github.com/Sinoffate/null9/issues/934). The [plan](../../docs/plans/fourth-calls-and-streams.md#blur-what-is-behind-you)
has the rules. The app has it now: what worked moved to `app/packages/camera_background/`, and the [rules for
cameras](../../docs/cameras.md#what-is-behind-a-person) say how it behaves there. This folder still measures it, and looks for clear pictures.

## Result

**It works, and we recommend to build it for Windows and Linux.** Android has to wait for a try on
[a real phone](#on-a-phone).

- **No clear picture of the whole room got out,** not before the effect runs, and not when it fails. See
  [below](#no-clear-picture-by-mistake).
- **It needs no change to our build of the media library.** The library already has the place where the effect belongs.
- **It is fast enough:** about 9 ms for each picture of 720 lines, so 28 % of one processor core at 30 pictures a second.
- **It is not a promise of privacy.** In 16 % of the pictures, a small piece of the room showed clearly, and in 8 % a large one. What
  a person holds, and people behind them, often show. The app has to say so.
- **A plain color hides more, but not everything.** It gives away nothing of what is covered. The pieces that
  show clearly are the same.
- **A game that needs every core loses more than the 5 % of its pictures that the plan allows.** With one core free, it loses
  none. See [what to do about it](#next-to-a-game).

## Time for each picture

One thread, blur, the model for wide pictures. The first number is the middle one, and 95 of 100 pictures stay below the second:

| Picture | Our test machine, Linux | GitHub's Windows machine | GitHub's Arm machine, Linux |
| --- | --- | --- | --- |
| 640 x 360 | 7.7 / 8.6 ms | 9.5 / 12.9 ms | 7.6 / 7.7 ms |
| 1280 x 720 | 9.4 / 10.1 ms | 10.9 / 19.8 ms | 8.7 / 8.8 ms |
| 1920 x 1080 | 11.2 / 11.7 ms | 13.1 / 20.9 ms | 10.2 / 10.3 ms |
| 1280 x 720, square model | 14.7 ms | 20.4 / 22.0 ms | 14.2 / 14.4 ms |

- **The picture is late by this much,** because the library waits for the effect. Nothing else waits, so the delay is the
  time in the table.
- **Loading the model** takes about 50 to 100 ms. Until then, no picture comes out.
- **The size matters little,** because the model always sees the same small picture of 256 x 144.
- **Google's own program is faster:** 2.4 ms for the model on our test machine, and ours 5.4 to 6 ms. We took
  [tract](https://github.com/sonos/tract) because our noise removal already has it, it is written in Rust, and nothing has to
  be added for each system. If a phone gets too hot, this is the first thing to change.
- The Arm machine has the same kind of processor as a phone, but it is a server. It shows that the effect runs there, not how
  fast a phone is.

### Next to a game

A made-up game with 60 pictures a second keeps several cores busy for 10.5 of every 16.7 ms. This is the part of its
pictures that came too late, on machines with 4 cores. The first number in each field is Linux, the second Windows, the third Arm:

| Camera | The game needs 3 cores | It needs all 4 |
| --- | --- | --- |
| None | 0 / 0.3 / 0 % | 0 / 7 / 0 % |
| 360 lines, 30 a second | 0 / 0.3 / 0 % | 16 / 32 / 0 % |
| 720 lines, 30 a second | 0 / 0.3 / 0 % | 55 / 19 / 0.7 % |
| 1080 lines, 30 a second | 0 / 0.3 / 0 % | 39 / 26 / 0 % |
| 720 lines, 30 a second, the effect steps back | 0 / 0 / 0 % | 25 / 4 / 0.3 % |
| 720 lines, 15 a second, the effect steps back | 0.3 / 0 / 0 % | 12 / 3 / 0 % |
| As in the app, 720 lines, two runs on Linux | 0 and 0.3 % | 16 and 21 % |

- **The second column is the worst case.** The game waits for the slowest of its four threads, so anything that runs on any
  core makes it late. Few games keep every core busy like this. The numbers vary a lot, which is why 720 lines look worse than 1080
  on Linux. On Windows, the game alone was late too.
- **"Steps back"** means that the effect's thread has a lower priority than the game. It helps the game. On Linux and Arm, the
  camera kept its pictures. On Windows, with all 4 cores busy, it fell from 30 to 21 a second, and even without stepping back to 25. Single
  pictures then took 50 to 280 ms. That is when the guard may hold the picture back, and the app has to say why.
- **So the 5 % hold on a computer with a core to spare,** and not on one without.
- **"As in the app"** steps back too, and takes only every second picture while the computer is busy. The camera gave about 20 a second
  next to the game on all 4 cores. The same two runs without the limit of 60 pictures a second lost 16 and 17 % of the game's pictures, and with 30 from the camera 25 to 30 %.
- No graphics card was part of this. The effect doesn't use one.

## How often something of the room shows

"A clear piece" is a connected patch of the room of at least 48 x 48 dots in a picture of 1280 x 720. Dots at the edge of the person
don't count. A "large" one has 150 x 150. "Person gone" is how much of the person was blurred too.

| Wide model | Pictures | A clear piece | A large one | Of the whole room | Person gone |
| --- | --- | --- | --- | --- | --- |
| Recordings in 12 rooms, usual light | 802 | 16 % | 8.4 % | 0.5 % | 0.1 % |
| The same, little light and noise | 802 | 2 % | 0.0 % | 0.0 % | 3.8 % |
| The same, with someone behind | 802 | 28 % | 10.2 % | 0.7 % | 0.1 % |
| Photos of people | 40 | 18 % | 5.0 % | 1.7 % | 3.4 % |
| Photos of people who hold something large | 11 | 73 % | 45.5 % | 9.3 % | 0.4 % |
| Rooms without anyone | 55 | 5 % | 1.8 % | 0.1 % | |

| Square model | Pictures | A clear piece | A large one | Of the whole room | Person gone |
| --- | --- | --- | --- | --- | --- |
| Recordings in 12 rooms, usual light | 802 | 22 % | 14.2 % | 0.9 % | 0.3 % |
| The same, little light and noise | 802 | 16 % | 8.4 % | 0.7 % | 8.9 % |
| The same, with someone behind | 802 | 45 % | 19.7 % | 1.4 % | 0.5 % |
| Photos of people | 40 | 15 % | 7.5 % | 2.9 % | 0.7 % |
| Photos of people who hold something large | 11 | 64 % | 45.5 % | 10.0 % | 0.1 % |
| Rooms without anyone | 55 | 7 % | 1.8 % | 0.1 % | |

- **The wide model is better for a call, and cheaper.** We recommend that one.
- **All large pieces of the recordings came from one of the 12 rooms,** where a pale kitchen counter shows right
  next to the person in nearly every picture. So it depends on the room: most show nothing large, and a few show something all the time.
- **What else showed:** parts of a sofa, a lamp or a wall next to the person, window blinds at night, and the shadow of the person.
- **Someone who walks by behind is often not hidden.** At least a fifth of them showed clearly in 36 % of the pictures. The model looks for
  people, and they are one.
- **What you hold shows.** The model was made to keep it. A letter or a card in front of the camera is not hidden.
- **Being stricter hardly helps.** With a far stricter limit, pieces still showed in 15 % of the pictures instead of 18 %, in an early
  run. The model is sure of itself where it is wrong.

### What the blur gives away

The blur leaves only 12 averages from top to bottom, so finer detail is gone and can't be computed back. To try that, a program had to
tell which letter hangs on the wall. It knew the font, the size, the place and how the blur works, which nobody in a call does:

| Height of the letter, in a picture of 720 lines | Our blur | A light blur |
| --- | --- | --- |
| 15 | 4 %, as by chance | 88 % |
| 30 | 4 %, as by chance | 100 % |
| 60 | 77 % | 100 % |
| 90 and more | 100 % | 100 % |

So text on a page or a screen is safe behind it, and a large poster is not. Colors and large shapes stay, such as a window or a bed.
The plain color gives away nothing of this.

### The pictures

- **Photos:** 51 with people and 55 without, from [Open Images](https://storage.googleapis.com/openimages/web/index.html). The photos are under CC BY 2.0, and the outlines of
  the people under CC BY 4.0. We chose them before we looked at any result: one adult whose body reaches the lower edge.
- **Recordings:** two people who turn their heads, from Intel's [sample videos](https://github.com/intel-iot-devkit/sample-videos) under CC BY 4.0. They sit in front of a plain wall,
  so a program can cut them out and put them into photos of 12 rooms.
- **No picture is in this repository,** only the numbers and hashes of the files in `score/pictures.csv`. `blurscore` downloads
  the recordings and outlines. The photos come from Open Images' own page, see [below](#repeat-it).
- **Two people and 40 photos are few.** They can't show whether it works equally well for everyone. A person in front of a real room
  also throws light and shadows that a pasted one does not.

## No clear picture by mistake

The app's own guard, `native/guard.h` and `rust/effect/src/guard.rs` in `app/packages/camera_background/`, gets every picture first, and gives out only what
the effect changed, or nothing. So the clear picture never comes back by itself. The [rules](../../docs/cameras.md#what-is-behind-a-person) say when it tries again.

`library/through.cpp` sends a made-up camera through our own build of the media library, in a call of 7 seconds between two ends. The room is
a checkered wall, so that a clear picture is easy to tell:

| | Clear pictures in the preview | Clear pictures at the other end |
| --- | --- | --- |
| The effect works | 0 of 150 | 0 of 146 |
| It never starts | 0 of 0 | 0 of 0 |
| It gives an error or crashes after a second | 0 of 30 | 0 of 26 |
| It is too slow after a while | 0 of 44 | 0 of 40 |
| The person looks at their room in a second picture | 0 of 151 | 0 of 147 |
| The person shows their room as it is | 187 of 213 | 186 of 208 |
| Without the guard | 187 of 213 | 187 of 208 |
| The guard comes two seconds late | 54 of 211 | 53 of 206 |
| The guard is taken away during the call | 67 of 150 | 66 of 145 |

The last four show that the test finds clear pictures, and the last three what the app must never do. The preview shows the same pictures as the other end.
The table is from Linux. `app/integration_test/cameras_test.dart` looks for clear pictures in a real call of the app.

## Where it goes in the app

| | Windows and Linux | Android |
| --- | --- | --- |
| Place | `FlutterWebRTCBase::AddVideoProcessor` in flutter_webrtc 1.8.0, over `RTCVideoSource::AddProcessor` in the library | `LocalVideoTrack.addProcessor` in flutter_webrtc 1.8.0 |
| When | After the camera gave the picture, before the preview and before it is encoded, so also before it is encrypted | The same |
| Change to our library | None | None |
| To send nothing instead of a cover | Give back no picture | Not possible: no picture crashes it, so it has to be the cover |
| Tried here | Yes, with our library but without the plugin | No, only built for it and read in the source |

For whoever builds it:

- **Put the guard in before anything else gets the track.** On Windows and Linux, flutter_webrtc starts the camera before the track exists, and the
  guard can only be added to a track. The app adds it as the first thing after opening, when nothing shows or sends the track yet.
- **If adding it fails, the camera must not start.** `AddVideoProcessor` says so only through what it returns.
- **Stop the camera before taking the guard away.** Without it, the next picture is clear. The same goes for turning the blur off: only a
  press by the person may do that.
- **Once for all sizes.** The library makes the smaller sizes of a picture after this place, so the effect runs once for each picture.
- **On Android, pictures lie on their side** and often are on the graphics chip. The effect can turn them, and a test checks that. Getting
  them off the chip costs time that we have not measured.
- **Clean up after tract.** It leaves the processor in a state that made everything after it on the same thread slower, by about 5 ms for each
  picture. `tidy_processor` in `model.rs` fixes that.

## The models and their library

| Part | Licence | Pinned by |
| --- | --- | --- |
| [MediaPipe selfie segmentation](https://ai.google.dev/edge/mediapipe/solutions/vision/image_segmenter), wide and square, 250 KB each | Apache 2.0 | Hash in `build.rs` of the effect |
| [tract-tflite](https://github.com/sonos/tract) 0.23.12 | MIT or Apache 2.0 | Hash in `Cargo.lock` |

Both models end with a step that only Google's program knows. `model.rs` leaves it out of the file and does it in Rust. The result differs from that of
Google's own program by 0.0001 on average, from 0 to 1. Nothing is sent to Google: the build downloads the models, and the program has them inside.

## Repeat it

The tests of the effect and its guard are in `app/packages/camera_background/rust/`.

```sh
cargo run --release --locked -- measure
cargo run --release --locked -- beside
```

Clear pictures, with the unpacked library from our [releases](https://github.com/Sinoffate/null9/releases). It needs a sound device. On a machine without one, start PulseAudio with
`pactl load-module module-null-sink`:

```sh
library/build.sh <folder of the unpacked library>
target/through works
```

On Windows, `library\build.cmd` takes the folder around the unpacked library.

How often something shows. `rooms` takes 3 minutes on 4 cores, and the others less:

```sh
cargo build --release --locked
cd score
python3 -m venv .venv
.venv/bin/pip install --require-hashes -r requirements.txt
.venv/bin/python -m unittest
.venv/bin/python -m blurscore rooms    # or photos, empty, letters
```

The first run stops and writes the names of the photos to `score/files/photos.txt`. Give that list to the downloader that
[Open Images](https://storage.googleapis.com/openimages/web/download_v7.html) offers for a list of pictures, with `score/files` as its
folder. Then run it again. `blurscore` checks the hash of each photo. `letters` needs none of them.

A folder as the last word of `rooms` or `photos` gets pictures of the worst cases. They show real people, so don't publish them.

## On real devices

### On a phone

It needs a computer with `adb`, the Android NDK, and a phone with USB debugging on. Build it as the step "Build it for phones" in the
[workflow](../../.github/workflows/blur-trial.yml) does. Then:

```sh
adb push target/aarch64-linux-android/release/blur-trial /data/local/tmp/
adb shell chmod +x /data/local/tmp/blur-trial
adb shell /data/local/tmp/blur-trial measure
adb shell dumpsys battery | grep temperature
adb shell /data/local/tmp/blur-trial hold 720 30 10
adb shell dumpsys battery | grep temperature
```

`hold` runs the effect for 10 minutes as in a call. 1,800 pictures in each minute means that it kept up. The temperature is in tenths of a degree. Start with a phone that
has cooled down and is not charging fast. **Good enough** is 95 of 100 pictures below 20 ms at the end, and a rise of less than 8 degrees. We chose
these two limits ourselves. The camera, the encoding and the screen add to the heat, so the app has to be tried again when it is built.

### Next to a real game

Build it on Windows, start a game and note its pictures a second, for example with [PresentMon](https://github.com/GameTechDev/PresentMon). Then run this while playing the same
scene, and compare:

```sh
target\release\blur-trial hold 720 30 5
```

## What is left

- A real phone, a real game and a real camera, and the app on a real Windows computer.
- More people, in front of real rooms.
- Smoothing from one picture to the next. The edge can flicker. We left it out, because it can also make an old mistake stay longer.
