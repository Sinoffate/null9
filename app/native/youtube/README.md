# YouTube's player in the app

Flutter can't show a web page by itself. So for [watching together](../../../docs/watch-together.md)
the app lays the system's own web view over a part of its picture, with `youtube/page.html` in it.

| System | Web view | Code |
| --- | --- | --- |
| Windows | WebView2, which Windows brings | `windows/runner/youtube_window.cpp` |
| Linux | WebKitGTK 4.1, if it is installed | `linux/runner/youtube_window.cc`, and the library here |
| Android | The system's | `YoutubeWindow.kt` |

`lib/watch_together/youtube_player.dart` says where it lies, and hides it while something of the
app is in front. `youtube_follower.dart` keeps it at the moment where everyone is.

## What keeps it apart

- The page comes from the app. Its address belongs to nobody and is never asked. YouTube wants
  it, to know which app its player is in.
- It may load only YouTube's script and player. Other addresses are refused. A link that someone presses
  goes to the browser, and only if it leads to YouTube.
- It may not use the microphone, the camera or any other permission, and it can't read files. On Windows
  and Linux it has no cookies of before. On Android they are deleted when it closes.
- The app takes only the few lines in `PlayerNews` from it, and drops the rest.
- Nothing of it runs in the app's own process, except for the system's code that shows it. Under Linux it
  runs only in WebKit's sandbox, which needs `bwrap`.

## Linux

The library is apart from the app, so that the app also starts without WebKitGTK. The app opens it
only when someone watches. Without it, without WebKitGTK or without a working sandbox, the video opens in the
browser at the right moment. To build it, install `libwebkit2gtk-4.1-dev`. CMake says so if it is missing.

## Test

`test/watch_together/` covers all but the web views. To see one, start a video on each system, and:

1. Play, pause and skip on a second device. Both are within a second of each other.
2. Open a menu or a window of the app over the player. It pauses and goes away, and comes back at
   the right moment.
3. Minimize the app. The sound stops.
4. Press YouTube's name in the player. The browser opens.
