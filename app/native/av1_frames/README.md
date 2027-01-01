# Encrypted AV1

Two small steps around the encryption of AV1 shares
([#536](https://github.com/Sinoffate/null9/issues/536)). The apps for
Windows and Linux send and play it, if someone chooses it.

WebRTC reads an AV1 frame to cut it into packets, but only after the frame was encrypted. It finds
nothing it knows, and viewers get no picture. So:

| Step | When | What it does |
| --- | --- | --- |
| `Wrap` | After the encryption | Puts the encrypted frame, unchanged, behind a few fixed bytes that look like the start of an AV1 frame |
| `Unwrap` | Before the decryption | Takes it out. Drops any frame where one byte is not as `Wrap` writes it |
| `Gate` | After the decryption | Drops what our shares never have, before the decoder (dav1d) sees it |

The encryption, its keys and all other codecs stay as they are, and no step knows a key. The fixed
bytes only tell key frames from others, which the media server can see anyway.

The gate lets through the main profile with 8 bits and 4:2:0, up to 4096 × 2304, and only frames
that are shown at once, in the size of the video. It reads the headers and not the picture itself.

| File | What it is |
| --- | --- |
| `av1_frames.h` | The three steps |
| `av1_steps.h` | Puts them around the media library's encryption |
| `av1_frames_test.cc` | Tests the steps. `samples/` holds short test patterns from three encoders, some with what the gate refuses |
| `av1_steps_test.cc` | Tests that frames of every other format pass byte for byte, with stand-ins for WebRTC from `stand_ins/` |
| `fuzz.cc` | Tries the steps with random input |

Two media libraries use both headers, each through a patch that changes only where the encryption
is attached, and only for video. Sound never passes through these steps:

- the share part, through
  [webrtc-sys-0.4.2.patch](../../share_part/patches/webrtc-sys-0.4.2.patch)
- the Windows and Linux app, through [av1.patch](../webrtc/av1.patch). A change to the headers needs
  [a new build of the library](../webrtc/README.md#a-new-build)

## Test it

On any system with clang:

```sh
cmake -S app/native/av1_frames -B out -DCMAKE_CXX_COMPILER=clang++ -DCMAKE_BUILD_TYPE=RelWithDebInfo
cmake --build out
ctest --test-dir out --output-on-failure
mkdir -p found
out/av1_frames_fuzz -max_total_time=60 found app/native/av1_frames/samples
```
