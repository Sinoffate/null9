# Showing video with the graphics card

Shows every video on Windows, such as watched streams and cameras, with less work for the
processor. `fix_flutter_webrtc.cmake`, one folder up, builds it into the app.

## What was slow

WebRTC hands over each picture as three planes, one for brightness and two for color, which is
1.5 bytes a pixel. For each of them that Flutter showed, flutter_webrtc did this on the processor:

1. copy the picture, to turn it, also when it was upright already,
2. copy it again, to scale it, also when it had the right size already,
3. make RGB of it, with 4 bytes a pixel.

Flutter then sent those 4 bytes a pixel to the graphics card, on the thread that draws the whole
app.

## What happens now

```text
WebRTC's thread for this video: planes ──▶ card: turn, make RGB ──▶ shared picture
Flutter's thread:                                                    opens it, draws it
```

- The planes go to the card as they are. A small program there turns the picture and makes RGB,
  with the same numbers as before (BT.601), so nothing looks different.
- It waits until the card is done, on WebRTC's thread, so Flutter never shows half a picture.
- Only a picture that comes before Flutter took the last one is drawn on Flutter's thread, once it
  asks. There it waits at most a tenth of a second for the card, and after that not at all until
  the card answers on another thread again. Otherwise a card that hangs would stop the whole app.
- Three pictures take turns, because Flutter may still be drawing the one before. This takes more
  of the card's memory than before: about 28 MB for a video of 1920 x 1080 instead of 8, and 8 MB
  less of the computer's.
- While nobody looks at a video, for example because the window is minimized, only its newest
  picture is kept, and nothing is drawn. It is drawn once Flutter asks for it.

If Windows gives the app no real graphics card, or one that can't do this, everything stays as it
was before. The app finds that out when it shows its first video, by drawing a small picture. If a
card refuses a picture later, the one before stays until the next comes. If Windows resets the
card, the next picture starts anew. The app's log says what the card refused, with Windows' number
for it, but nothing about the picture.

Whoever shares decides how large a picture is. More pixels than 7680 x 4320 are refused, because
already those take about 450 MB of the card's memory.

The shared pictures have no lock of their own, because Flutter can only open that kind. Another
program of the same person on the computer could open one if it guessed its handle. Such a program
can usually record the screen anyway.

No video gets closer to the driver than before. It only sees finished pictures, after the
decoder. It never sees what came over the network. [Decoding](../hw_watch/README.md) happens in a
program of its own.

## What it saves

Measured on 2027-01-02 in one short run of the test below, in percent of one processor core. Flutter's
own extra copy, which is gone too, isn't counted in "before".
[All lines](https://github.com/Sinoffate/null9/pull/1176#issuecomment-8303024208) are in the pull
request.

| Streams | RTX 4090, before | now | AMD built in, before | now |
| --- | --- | --- | --- | --- |
| 1920 x 1080 at 60 | 7.1 | 2.7 | 9.8 | 3.5 |
| 3440 x 1440 at 60 | 17.2 | 1.2 | 28.6 | 3.5 |
| 3840 x 2160 at 60 | 31.7 | 3.1 | 38.4 | 3.5 |
| 15 of 640 x 360 at 30 | 3.9 | 4.7 | 7.1 | 3.5 |

## The parts

| File | What is in it |
| --- | --- |
| `card.h` | The card that Flutter draws with, and the program that makes RGB |
| `picture.h` | One video: its planes, and the three pictures |
| `newest.h` | When to draw, and on which thread |
| `card_video_renderer.h` | Connects this to flutter_webrtc |
| `card_failure.h` | What the card refused, for the app's log |
| `hw_show_test.cc` | The test, also for numbers from a real card |

It uses nothing but Windows, so there is no licence to add.

## Test it

On Windows, with Visual Studio, and with `FLUTTER_WEBRTC_LIBWEBRTC_DIR` set to
[our build of WebRTC](../webrtc/README.md):

```sh
cmake -S app/native/hw_show -B out
cmake --build out --config Release
out/Release/hw-show-test.exe
```

It compares the pictures with those that WebRTC's library makes on the processor, also turned,
in odd sizes and with 15 streams at once. Then it measures both ways. Only a computer with a
graphics card gives numbers that mean something. There it runs through
[tests/graphics-card/](../../../tests/graphics-card/README.md).

`integration_test/video_colors_test.dart` in the app checks that Flutter shows such a picture with
the right colors, and the right way up. The "Show video" checks run both, without a graphics card.
