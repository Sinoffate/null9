# YouTube trial

This tries whether YouTube's own player works in a window of a program, for
[watching videos together](../../docs/watch-together.md) and
[#529](https://github.com/Sinoffate/null9/issues/529). Nothing here is part of the app.

- `page.html` is the page around the player. It starts, pauses and skips a video, and writes down
  how long each took and how far off the player was. If the system blocks the start, it asks for a press in
  the picture and goes on.
- `windows.cpp` shows it with WebView2, which comes with Windows 11 and most of Windows 10.
- `linux.cpp` shows it with WebKitGTK, which most Linux systems have or offer.
- `android/` shows it with Android's own web view.
- `fake.js` stands in for YouTube, to test the programs without it.

All show the player as a part of the system's window, above their own buttons, so nothing is in front of it.
They tell YouTube the app's id, keep nothing on the disk after they close, and refuse every other
page, new windows, the camera and the microphone.

**Starting one contacts YouTube,** which sees the internet address of the computer and may show an
advertisement. An advertisement makes the first times longer.

## Running it

On Windows, start `youtube-trial.exe` from the
[workflow's](../../.github/workflows/youtube-trial.yml) files. It also writes `youtube-trial.txt`
beside itself. On Android, install
`youtube-trial.apk`, from the same place. On Linux, with the development files of `webkit2gtk-4.1`:

```sh
g++ -std=c++17 -O2 -o youtube-trial linux.cpp $(pkg-config --cflags --libs webkit2gtk-4.1)
./youtube-trial page.html
```

`--quit` closes it after the test, and fails if a step did. `--fake fake.js` (on Windows only
`--fake`) leaves YouTube out.

## Results

With `fake.js`, every step passes on Linux (WebKitGTK 2.52.6, here also in WebKit's sandbox) and on
Windows (WebView2 158.0.4370.61). The Android program builds, but hasn't run yet.

With YouTube, on GitHub's machines, the player loads and is ready after 0.4 s on Windows and about 1 s
on Linux. It then refuses both videos with error 150, which YouTube explains as "not allowed in
embedded players". On Linux, the trial also reads the screen, and there the player says "Sign in to
confirm you're not a bot". So YouTube distrusts GitHub's addresses, and the number alone doesn't tell
why a video won't play: the app must leave the player's own words in sight. It isn't error 153, which a
missing app id gives.

On a computer at home with Windows (WebView2 159.0.4402.78), YouTube doesn't ask that. The player was
ready after 0.3 s, and then the browser blocked the start. WebView2 lets sound start only after a press
inside the page, unless the program asks for `--autoplay-policy=no-user-gesture-required`. The first
trial didn't ask, and now it does. Every trial checks this first, also with `fake.js`. The app needs it
too, because there the press is beside the player, or someone else's.

With that, every step passed there on the next run, and the person saw and heard the video well:

| What | Result |
| --- | --- |
| Ready | 0.3 s |
| Starts at 60 s | After 0.5 s, at 60.01 s |
| Plays for 8 s | At most 0.04 s off |
| Pauses | At once, and stays paused |
| Skips while paused | Exactly, and stays paused |
| Goes on | After 0.3 s |
| Skips while playing | 0.2 s behind, 3 s later |
| Waits at 90 s without playing | Ready after 0.1 s, and starts 0.3 s after the order |

So an app that is told where everyone is stays well within the second that the design allows.

## Not tried yet

- The program on Android, and on a Linux computer at home.
- Full screen, and several screens with different scales.
- Long videos, live videos, and those that YouTube allows only for people who have signed in.
