# The last seconds of a stream

Keeps the last seconds of a watched stream in memory, for
[instant clips](https://github.com/Sinoffate/null9/issues/635). **Nothing in the app uses it yet.**
The pictures come through `encoded_video.patch` in
[our build of the media library](../webrtc/README.md).

The pictures stay as they came: decrypted, but still encoded, so 30 seconds at 8 Mbps take 30 MB.
The sound is decoded, which takes another 6 MB. No code here looks inside a picture, and none of it
writes to the disk or to a log.

## What it promises

| Promise | How |
| --- | --- |
| What it holds can be played from its start | Pictures go in groups that each begin with a key frame, and it only drops whole groups. After a gap, it waits for the next key frame |
| Never larger than asked for | Beyond the limit, the oldest groups go. A single group that is too large goes as a whole |
| Never older than asked for, plus 10 seconds | Also when the sender never sends a key frame, or nothing at all |
| Never more than 2 minutes or 512 MB | Whatever the caller asks for |
| Empty after `Clear()` and `Stop()` | Both take effect before they return. After `Stop()`, nothing gets in any more |

What `Copy()` gave out stays in memory until whoever asked for it lets go.

## Key frames

Null9's shares have a key frame only when a viewer needs one. So `WantsKeyFrame()` says when to ask
the sender: 5 to 6 seconds after the last one. A key frame reaches every viewer, so the first who
asks does it for all of them, and 20 viewers cost no more than one. It asks less and less often
when no answer comes, and not at all while the picture stands still.

## For whoever connects it

- Only add what the app shows, after its check of keys, encryption and codec. Never add a voice.
- Call `WantsKeyFrame()` about every second, but not on the thread that brings the pictures. WebRTC
  would wait for that thread, and hang.
- At the end, call `Stop()` first, and then take the opening away.
- A stream can change its size or format in the middle. Each picture says what it is, but the
  size can lag behind by one key frame, so whoever saves a clip reads it from the picture.

## Test it

```sh
cmake -S app/native/stream_buffer -B out -DSANITIZE=address,undefined
cmake --build out
ctest --test-dir out --output-on-failure
```

`-DSANITIZE=thread` looks for faults between threads instead. Leave it out on Windows.

`fuzz.cc` tries random sizes, numbers and times, such as the largest pictures there can be, and
floods of tiny ones. It needs clang:

```sh
cmake -S app/native/stream_buffer -B out -DSANITIZE=address,undefined -DFUZZ=ON \
  -DCMAKE_CXX_COMPILER=clang++ -DCMAKE_BUILD_TYPE=RelWithDebInfo
cmake --build out
out/stream-buffer-fuzz -max_total_time=60 -max_len=2000
```
