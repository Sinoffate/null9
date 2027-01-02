# Encoding shares on the graphics card

Encodes H.264, H.265 or AV1 with the graphics card, so that a share leaves the processor to the
game or work that is shown ([#27](https://github.com/Sinoffate/null9/issues/27)). The
[share part](../../share_part/README.md) uses it, on Linux only under Wayland so far. Under
X11, shares are encoded as VP8 on the processor.

People can choose AV1 for a share ([#536](https://github.com/Sinoffate/null9/issues/536)).
**Nothing asks for H.265 yet,** because the rest of
[#508](https://github.com/Sinoffate/null9/issues/508) comes first. NVENC and Media Foundation can
make both, if the card can: AV1 takes a GeForce RTX 40, a Radeon RX 7000, an Intel Arc, or newer.
VA-API can't yet, because we have no card of AMD or Intel to try it on under Linux.

## On Windows

There are two ways to the card. Both find the encoder in the card's driver, so nothing of the
makers ships with Null9, and the picture stays on the card until it is encoded.

- **NVENC** is NVIDIA's own way. We offer its presets P1 (fastest) to P5 (best quality). P6 and
  P7 give the same video as P5 with our settings. It needs a driver from 2022 or later.
- **Media Foundation** is a part of Windows, and works with AMD, Intel and NVIDIA cards.

| File | What is in it |
| --- | --- |
| `encoder.h` | What both ways have in common |
| `format.h` | The formats, also for Linux |
| `nvenc.cc` | NVENC |
| `media_foundation.cc` | Media Foundation |
| `to_nv12.cc` | Turns a picture into the form that encoders take |
| `part.h` | Which part of a picture both of them take, for the [zoom](../../share_part/README.md#the-zoom) |
| `small_picture.cc` | Makes a small copy on the card for the preview, and never waits for it |
| `hw_share_test.cc` | The test, also for real graphics cards |

## On Linux

The files are in `linux/`. The picture comes from the computer's memory, already as NV12.

- **NVENC** works as on Windows, with the same settings from `nvenc_settings.h`.
- **VA-API** is what the drivers of AMD and Intel offer. It leaves the headers of H.264 to us.

| File | What is in it |
| --- | --- |
| `encoder.h` | What both ways have in common |
| `nvenc.cc` | NVENC |
| `vaapi.cc` | VA-API |
| `h264_headers.cc` | The headers for VA-API |
| `hw_share_test.cc` | The test, also for real graphics cards |
| `made_up_driver.cc` | A driver for the test, where there is no graphics card |

Both load the driver's libraries only when they are there, so a computer without them can still
share. `libcuda.so.1`, `libnvidia-encode.so.1`, `libva.so.2` and `libva-drm.so.2` are found by
name where the system keeps its libraries.

## Encryption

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
- Under Linux (WSL 2, 2026-12-29), NVENC on the same card also kept 60 at 1080p and 4K, with 7 and
  11% of one core, and stayed within 1% of the bitrate before and after it was halved.
- The graphics inside an AMD processor kept 60 at 1080p and 1440p, and reached 47 to 52 at 4K.

## Try it on a real graphics card

### Windows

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

It does the same with H.265 and AV1, for the fastest and the best preset, and prints which parts the
frames have. To look at the pictures it needs Microsoft's HEVC Video Extensions and AV1 Video
Extension. Without them it says that nobody looked, and checks the rest.

### Linux

It needs `ffmpeg`, and `libva` with the driver of the card for AMD and Intel. It also runs in
Windows' own Linux, WSL 2, where the driver of Windows gives it the graphics card.

1. Get `hw-share-test-linux` from the newest run, as above.
2. Run `chmod +x hw-share-test && ./hw-share-test`. It takes about a minute, and sends nothing.

It checks the same as on Windows, without the look at the card's video part and
the comparison with the processor.

Without a graphics card, `ctest` runs the VA-API part with a made-up driver. That one loses
nothing, so a decoder has to give exactly the pictures that went in.
