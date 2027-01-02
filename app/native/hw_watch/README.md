# Decoding streams on the graphics card

Decodes the H.264 of watched streams on the viewer's graphics card, on Windows. The processor
takes over whenever that doesn't work. Streams in VP8, which come from the processor of whoever
shares, always stay on the processor.

It can decode H.265 too, but nothing sends or asks for that yet
([#508](https://github.com/Sinoffate/null9/issues/508)).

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

Windows has a decoder for H.265 only on some computers. So `h265_decoder.h` gives the slices to the
driver itself, together with the values that the filter read and checked.

## The parts

| File | Runs in | What it does |
| --- | --- | --- |
| `card.h` | App | The switch. While it is off, no program starts, and those that run end |
| `stream.h` | App | Starts the program, locks it in, and checks its answers |
| `connect.cc` | App | Gives this to WebRTC. Needs [our own build of it](../webrtc/README.md) |
| `shared.h` | Both | The block of memory |
| `program.h`, `main.cc` | Program | Takes a frame, gives a picture |
| `h264_filter.h`, `h265_filter.h` | Program | The filters |
| `bits.h`, `shape.h` | Program | What both filters use |
| `decoder.h` | Program | Windows' H.264 decoder, with the driver of the card |
| `h265_decoder.h` | Program | The card's H.265 decoder |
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
`on_card.cc` or `stream.cc`. Only such a run tries H.265. Error 0x800700E1 means that Windows'
virus protection blocked the program. In the app, the processor then decodes. The workflow has
Microsoft Defender scan both files, but Defender on people's computers can judge more strictly.
The run of "Hardware watch" on a pull request has the finished test: put both of its files into one
folder.

The filters are tested on Linux, with clang and ffmpeg:

```sh
app/native/hw_watch/test_filters.sh
```

This passes real streams through the H.265 filter, checks that their pictures stay the same, and
that it refuses changed and unusual ones. Then it tries both filters with random input for 40
seconds. The streams in `streams/` show ffmpeg's own test picture, encoded with x265.
