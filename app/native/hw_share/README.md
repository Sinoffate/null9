# Encoding shares on the graphics card

Encodes H.264 on Windows with the graphics card, so that a share leaves the processor to the
game or work that is shown ([#27](https://github.com/Sinoffate/null9/issues/27)). The
[share part](../../share_part/README.md) uses it on Windows. **The app does not share with that
yet.** Until it does, shares are encoded as VP8 on the processor.

There are two ways to the card. Both find the encoder in the card's driver, so nothing of the
makers ships with Null9, and the picture stays on the card until it is encoded.

- **NVENC** is NVIDIA's own way. We offer its presets P1 (fastest) to P5 (best quality). P6 and
  P7 give the same video as P5 with our settings. It needs a driver from 2022 or later.
- **Media Foundation** is a part of Windows, and works with AMD, Intel and NVIDIA cards.

| File | What is in it |
| --- | --- |
| `encoder.h` | What both ways have in common |
| `nvenc.cc` | NVENC |
| `media_foundation.cc` | Media Foundation |
| `to_nv12.cc` | Turns a picture into the form that encoders take |
| `hw_share_test.cc` | The test, also for real graphics cards |

What the encoder gives is not encrypted. That happens after it, in the media library.

## Measured on real graphics cards

On an RTX 4090, 2026-12-27, with 1080p at 60 frames a second and a target of 8,000 kbps. More dB
is better, and about 1 can just be seen.

| Encoder | Text | Moving landscape | Used | Largest frame |
| --- | --- | --- | --- | --- |
| NVENC P5, without looking first | 32.4 dB | 38.4 dB | 6,109 kbps | 82 KB |
| NVENC P5, looks at a small copy first (**ours**) | 38.0 dB | 41.0 dB | 7,979 kbps | 74 KB |
| The same at full size | 37.3 dB | 40.8 dB | 8,016 kbps | 76 KB |
| Adaptive quantization instead of a look | 29.8 dB | 39.8 dB | 6,774 kbps | 77 KB |
| Media Foundation | 37.4 dB | 40.4 dB | 7,274 kbps | 206 KB |

- The presets P1 to P7 differ by about 0.5 dB at most, and tuning for quality changes nothing.
- NVENC kept 60 frames a second up to 4K, with at most 3% of one processor core. Windows' own
  encoder on the processor took 34 to 51% of a core for 1080p.
- The graphics inside an AMD processor kept 60 at 1080p and 1440p, and reached 47 to 52 at 4K.

## Try it on a real graphics card

GitHub's Windows machine has no graphics card, so there the test only checks the parts around
the encoder, with Windows' own encoder on the processor.

1. Get `hw-share-test` from the newest
   [Hardware share run of `main`](https://github.com/Sinoffate/null9/actions/workflows/hw-share.yml?query=branch%3Amain+event%3Apush)
   (sign in to GitHub first). Do not take it from any other run: that one can hold a program
   that an outsider wrote. It is not signed, so Windows may warn about it.
2. Run `hw-share-test.exe` in a terminal. It takes one to two minutes, opens no window and sends
   nothing. Copy what it prints. The last line says whether everything is
   right.

For each card it checks that every picture arrives whole and in order, that key frames and the
bitrate follow what is asked, and that Windows sees the card's video part at work. It prints
the processor time for 1080p and 4K at 60 frames a second, and for the same 1080p on
the processor. It also prints how good text and a moving landscape look at the same bitrate, for every
preset of NVENC that we offer.
