# Decoding streams on the graphics card

Decodes the H.264 and AV1 of watched streams on the viewer's graphics card, on Windows. The
processor takes over whenever that doesn't work. Streams in VP8, which come from the processor of
whoever shares, always stay on the processor.

It decodes H.265 too ([#508](https://github.com/Sinoffate/null9/issues/508)). Nothing else in Null9
can, so the processor can't take over there. At its start, the app starts the program once to see
whether the card does it, and only then says to others that it plays H.265. If a stream fails later,
it asks for H.264. There is no H.265 with "Decode streams on the graphics card" off, or for those
who don't try what comes after 0.5.0.

## Why it is a program of its own

The video comes from someone else, and graphics drivers are not made to take video from people
who want to break them. The app has the keys of the call, so no driver may read such video
there. Each stream gets its own `null9-decode.exe`, which the app starts when the stream begins
and ends with it.

```text
app: receive, decrypt ──frame──▶ null9-decode.exe: filter ──▶ Windows' decoder and the driver
     show             ◀─picture──
```

Windows locks the program in. It starts in an AppContainer without any permission, with these
limits:

- No network, no files of the person, and no look at other programs.
- It can't start programs, and it ends when the app does, also after a crash.
- It gets one block of memory and two events from the app, and nothing else. No keys, and not
  the app's environment.
- It has one stream only, already decrypted.

If Windows can't lock it in, it doesn't start, and the processor decodes. What an attacker could
still do from inside is change the picture of their own stream, and use a hole in the kernel's
part of the driver. The filter makes the second one harder.

The app believes nothing that comes back. It reads the size of a picture once and checks it,
knows by itself where the picture is, and waits at most a second for an answer, or three for the
first one.

## The filter

[h264_filter.h](h264_filter.h) runs in front of the decoder, in the same program. It lets
through only parameter sets and pictures, only of the plain kinds that encoders of shares make,
and writes the parameter sets anew. It allows up to 4096 by 2304 pixels. The processor decodes
everything else.

[h265_filter.h](h265_filter.h) does the same for H.265, and is stricter, because only Null9's own
encoders will send it. It lets through one kind of video: the Main profile, so 8 bits and 4:2:0,
with slices made only from earlier pictures. It refuses anything else that would make a decoder do
more, such as tiles, weights, tables of their own and pictures that are kept for long. It leaves
out every message beside the picture. It also refuses a frame whose first slice begins after byte
255, because the media library encrypts from there on and counts it in one byte.

[av1_filter.h](av1_filter.h) goes further. The driver gets no header of AV1 at all, only values that
the filter read and checked, and the compressed tiles. It lets through the Main profile with 8 bits
and 4:2:0, in one layer, where each frame is shown at once in the size of the video. A new header of
the video only counts with a key frame. It refuses what our encoders have no use for and what makes
a decoder do more: film grain, pictures that are made larger, copies from within the picture,
movement of the whole picture, tables of their own, pictures without any loss, more than 16 tiles,
and the short form that names references. Segments with their own quality, and the filters after
decoding, may pass, each value within the limits of the specification. It refuses a frame with any
other unit in it, and never just leaves the unit out.

Windows has a decoder for H.265 and AV1 only on some computers. So `h265_decoder.h` and
`av1_decoder.h` give the slices or tiles to the driver themselves, together with the values that the
filter read and checked.

## The parts

| File | Runs in | What it does |
| --- | --- | --- |
| `card.h` | App | The switch. While it is off, no program starts, and those that run end. After three failures, a format stays with the processor |
| `stream.h` | App | Starts the program, locks it in, and checks its answers |
| `connect.cc` | App | Gives this to WebRTC. Needs [our own build of it](../webrtc/README.md) |
| `shared.h` | Both | The block of memory |
| `program.h`, `main.cc` | Program | Takes a frame, gives a picture |
| `h264_filter.h`, `h265_filter.h`, `av1_filter.h` | Program | The filters |
| `bits.h`, `shape.h` | Program | What the filters use |
| `decoder.h` | Program | Windows' H.264 decoder, with the driver of the card |
| `h265_decoder.h`, `av1_decoder.h` | Program | The card's decoders for H.265 and AV1 |
| `av1_values.h` | Program | The values of an AV1 frame as drivers take them |
| `driver.h` | Program | Has the driver decode, for both of these |
| `on_card.h` | Program | Finds the card, and gets pictures out of its memory |

It uses nothing but Windows, so there is no licence to add.

## Test it

On Windows, with Visual Studio:

```sh
cmake -S app/native/hw_watch -B out
cmake --build out --config Release
out/Release/hw-watch-test.exe
```

The test makes streams with the encoders of [hw_share](../hw_share/README.md) and checks:

- every picture, also after a change of size and from the middle of a stream,
- damaged frames,
- programs that crash, hang or lie,
- what a locked-in program can reach,
- the switch.

On a card that makes and decodes AV1, it also compares bitrates: a game beside a page of text in H.264
with all that a share may take, and in AV1 with 50 to 100% of that. It prints how good both halves
look. Nothing there counts as wrong.

Then it measures how much of the processor watching takes. Each part runs in a copy of the test of
its own. So if a driver crashes or never answers, the test says where, and goes on with the next
part.

On a person's computer it runs through `tests/graphics-card/`, as an account that has no network.
Give it the argument `without-network` there. It then says that it can't show whether the walls
stop the network, and checks everything else as always. The run on GitHub never uses this.

The test prints how alike each picture is. NVENC's lowest are about 29 dB at 4K, most likely the
key frames: one frame gets no more than the bits of 6, so that it arrives soon
(`kFramesInBuffer` in [nvenc_settings.h](../hw_share/nvenc_settings.h)). With the same limit and
pictures, x265 gave 29.5 dB for a key frame, and more than 40 dB from the 8th picture after it,
which is 0.13 seconds later.

GitHub's machines have no graphics card, so there Windows' decoder on the processor stands in for
it. Run it on a computer with a real card after a change to `decoder.cc`, `h265_decoder.cc`,
`av1_decoder.cc`, `av1_values.h`, `driver.cc`, `on_card.cc` or `stream.cc`. Only such a run tries
H.265 and AV1. Error 0x800700E1 means that Windows' virus protection blocked the program. In the
app, the processor then decodes. The workflow has Microsoft Defender scan both files, but Defender
on people's computers can judge more strictly. The run of "Hardware watch" on a pull request has the
finished test: put both of its files into one folder.

On an RTX 4090, AV1 from NVENC decodes without an error, and keeps up with 60 pictures a second in
2560x1440 and 3840x2160. AV1 from the same card through Media Foundation numbers its frames, which
neither the filter nor the gate in front of the decoder on the processor takes. The app that shares
goes back to H.264 then, so the test leaves it out. Nobody has tried AV1 from AMD's and Intel's
encoders yet, nor decoded it on their cards.

The filters are tested on Linux, with clang, ffmpeg and Python:

```sh
app/native/hw_watch/test_filters.sh
```

This passes real streams through the H.265 filter, checks that their pictures stay the same, and
that it refuses changed and unusual ones. For AV1 it compares every value that the filter read with
what ffmpeg reads. Then it tries all filters with random input for 40 seconds. The streams in
`streams/` show ffmpeg's own test picture or made-up text, encoded with x265, libaom, SVT-AV1 and
rav1e. In two of the AV1 streams, a few bits of the headers are flipped, so that they have values
that these encoders don't write.
