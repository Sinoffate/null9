# Encoding shares on the graphics card

Encodes H.264 on Windows with the graphics card, so that a share leaves the processor to the
game or work that is shown ([#27](https://github.com/Sinoffate/null9/issues/27)). **The app
does not use it yet.** Until it does, shares are encoded as VP8 on the processor.

It uses Media Foundation, a part of Windows, which finds the encoder in the driver of an
NVIDIA, AMD or Intel card. Nothing of the makers ships with Null9. The picture stays on the
graphics card until it is encoded.

| File | What is in it |
| --- | --- |
| `encoder.cc` | Finds the encoder of a card and runs it |
| `to_nv12.cc` | Turns a picture into the form that encoders take |
| `hw_share_test.cc` | The test, also for real graphics cards |

What the encoder gives is not encrypted. That happens after it, in the media library.

## Try it on a real graphics card

GitHub's Windows machine has no graphics card, so there the test only checks the parts around
the encoder, with Windows' own encoder on the processor.

1. Get `hw-share-test` from the newest
   [Hardware share run of `main`](https://github.com/Sinoffate/null9/actions/workflows/hw-share.yml?query=branch%3Amain+event%3Apush)
   (sign in to GitHub first). Do not take it from any other run: that one can hold a program
   that an outsider wrote. It is not signed, so Windows may warn about it.
2. Run `hw-share-test.exe` in a terminal. It takes about half a minute for each card, opens no
   window and sends nothing. Copy what it prints. The last line says whether everything is
   right.

For each card it checks that every picture arrives whole and in order, that key frames and the
bitrate follow what is asked, and that Windows sees the card's video part at work. It prints
the processor time for 1080p, 1440p and 4K at 60 frames a second, and for the same 1080p on
the processor.
