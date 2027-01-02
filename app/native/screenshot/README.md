# Screenshots on Windows

The app opens this library when someone takes a screenshot, and gets a picture of every screen.
It cuts the part out itself, in `lib/screenshots/`.

- An ordinary screen is copied with GDI, which takes a few milliseconds.
- For an HDR screen, GDI gives washed out colors. Those pictures come from `../hdr_share`, so a
  screenshot has the same colors as a share.
- Null9's own windows are left out with `SetWindowDisplayAffinity`. Windows before version 2004
  puts something black in their place. If neither works there is no picture, and the app says so.
- Nothing is logged or written to disk.

Some games in exclusive full screen give a black picture. The app says so and offers to try again.

## Test

On Windows, with Visual Studio's C++ tools:

```sh
cmake -S app/native/screenshot -B out
cmake --build out --config Release
out/Release/null9-screenshot-test.exe
```

It shows a window for a moment and looks for its color, also as if the screen showed HDR. No
machine of ours has a real HDR screen.
