# App icon

A slashed zero and a nine, the same mark as in the app's title bar. It was drawn for
Null9.

| File | Use it for |
| --- | --- |
| `null9.svg` | 32 px and larger, and wherever an SVG works, such as a Linux menu entry |
| `null9-small.svg` | 24 px and smaller. The lines are thicker, so the mark stays readable |
| `null9-tv.svg` | The wide picture in the menu of an Android TV. Its text needs the app's font |
| `null9-1024.png` | Places that need one large picture. The corners are transparent |

These files are made from the drawings above. Remake them when the icon changes:

- `../windows/runner/resources/app_icon.ico` holds 16, 20, 24, 32, 40, 48, 64 and
  256 px. The three smallest come from `null9-small.svg`.
- `../linux/runner/tray.png` is `null9-small.svg` at 96 px, for the tray.
- `../android/app/src/main/res/mipmap-*/ic_launcher.png` is for Android 7. Newer versions
  use `drawable/ic_launcher_foreground.xml`, which repeats the same lines and also
  serves as the single-colour icon that follows the phone's theme.
- `../android/app/src/main/res/drawable-xhdpi/tv_banner.png` is `null9-tv.svg` at 320 by 180 px,
  the size that Android TV asks for.
