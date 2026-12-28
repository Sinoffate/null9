# HDR shares on Windows

Makes a share look right when the shared screen shows HDR
([#303](https://github.com/Sinoffate/null9/issues/303)). `fix_flutter_webrtc.cmake`, one
folder up, builds it into the Windows app.

## What was wrong

flutter_webrtc asks Windows for ordinary pictures, with 8 bits per color. On an HDR screen,
Windows makes those by cutting off everything brighter than 80 nits. People usually have
ordinary white at about 200 nits there, so even a gray page is over the limit, and the
share looks washed out. What was cut off can't be brought back later.

## What this does

- It looks once a second whether the shared screen, or the screen that the shared window is
  on, shows HDR now. Without HDR it does nothing, and the share is what it always was.
- With HDR, it asks Windows for the HDR picture (Windows.Graphics.Capture) and converts it
  on the graphics card. Turning HDR on or off during a share, or moving the window to
  another screen, works without sharing again. The window stays on the graphics card where its
  capture began, even if the new screen is connected to another one.
- Everything up to about 88% of ordinary white on the screen keeps its exact color. What is
  brighter gets closer together instead of all turning into the same white. Ordinary white
  becomes 241 of 255 on a typical screen, to leave room for lights and skies. `kKnee` in
  `to_sdr.cc` sets this.
- If any of it fails, the share goes on with the ordinary picture.

| File | What is in it |
| --- | --- |
| `to_sdr.cc` | The conversion, as small programs for the graphics card |
| `displays.cc` | Which screens show HDR, and how bright they are |
| `hdr_share.cc` | Captures the screen or window |
| `hdr_share_test.cc` | The test, also for a real HDR screen |

`integration_test/hdr_share_test.dart` in the app checks that a converted picture really
arrives in a share. The "HDR share" checks run it on Windows.

## Limits

- Only Windows needs this. KDE makes ordinary pictures of an HDR screen itself before an
  app gets them. GNOME with HDR has not been checked.
- The share itself stays ordinary (SDR). The library can't send HDR, because it only takes
  pictures with 8 bits per color, and Flutter can't show HDR on Windows. An ordinary share
  looks right on an HDR screen, because Windows shows it as bright as every other
  ordinary app.
- While HDR is on, both the ordinary and the HDR picture are captured. The first is thrown
  away, but it is what tells WebRTC when to send, and what the share falls back to.
- On Windows 10, a yellow frame shows around what is shared from an HDR screen. Windows 11
  lets the app hide it.
- Menus and small windows that belong to a shared window are left out on an HDR screen.

## Try it on a real HDR screen

Get `hdr-share-test` from the newest
[HDR share run of `main`](https://github.com/Sinoffate/null9/actions/workflows/hdr-share.yml?query=branch%3Amain+event%3Apush)
(sign in to GitHub first). Do not take it from any other run: that one can hold a program
that an outsider wrote. It is not signed, so Windows may warn about it.

1. Turn on HDR in the Windows display settings.
2. Run `hdr-share-test.exe` in a terminal, and leave the mouse alone for about half a
   minute. A small window with four colors appears on each screen, and then moves from screen
   to screen. Copy what it prints. The last line says whether everything is right.
3. In a call, share the HDR screen, and have someone with an ordinary screen look:
   - A white web page is white, not gray, and its text is easy to read.
   - Skin and game colors are neither pale nor too strong.
   - Clouds, lamps and explosions still have detail in them.
4. Share one window instead: first a browser, then an HDR game. Both have to look the same
   as when the whole screen is shared.
5. Turn HDR off and on with Windows+Alt+B during the share. The picture may stop for a
   moment, and then has to look right again.
6. Compare the game's own frame rate with and without the share.
