# Decoding streams on the graphics card

Decodes the H.264 of watched streams on the viewer's graphics card, on Windows. The processor
takes over whenever that doesn't work. Streams in VP8, which come from the processor of whoever
shares, always stay on the processor.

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

## The parts

| File | Runs in | What it does |
| --- | --- | --- |
| `card.h` | App | The switch. While it is off, no program starts, and those that run end |
| `stream.h` | App | Starts the program, locks it in, and checks its answers |
| `connect.cc` | App | Gives this to WebRTC. Needs [our own build of it](../webrtc/README.md) |
| `shared.h` | Both | The block of memory |
| `program.h`, `main.cc` | Program | Takes a frame, gives a picture |
| `h264_filter.h` | Program | The filter |
| `decoder.h` | Program | Windows' H.264 decoder, with the driver of the card |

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

Then it measures how much of the processor watching takes. GitHub's machines have no graphics
card, so there Windows' decoder on the processor stands in for it. Run it on a computer with a
real card after a change to `decoder.cc` or `stream.cc`. The run of "Hardware watch" on a pull
request has the finished test: put both of its files into one folder.

`fuzz.cc` tries the filter with random input, on any system with clang:

```sh
clang++ -std=c++17 -g -O1 -fsanitize=fuzzer,address,undefined \
  app/native/hw_watch/fuzz.cc app/native/hw_watch/h264_filter.cc -o fuzz
./fuzz -max_total_time=60 app/share_part/tests
```
