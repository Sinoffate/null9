# YouTube trial

This tries whether YouTube's own player works in a window of a program, for
[watching videos together](../../docs/watch-together.md) and
[#529](https://github.com/Sinoffate/null9/issues/529). Nothing here is part of the app.

- `page.html` is the page around the player. It starts, pauses and skips a video, and writes down
  how long each took and how far off the player was.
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

Starting, pausing and skipping with YouTube still has to be measured, on a computer at home.

## Not tried yet

- The player inside a Flutter window.
- Full screen, and several screens with different scales.
- Long videos, live videos, and those that YouTube allows only for people who have signed in.
