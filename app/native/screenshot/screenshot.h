// A picture of every screen on Windows, for the app to cut a part out of.
#pragma once

#include <cstdint>

extern "C" {

// lib/screenshots/screen_camera.dart has the same.
struct Null9Screen {
  // Where it stands among the other screens, in pixels.
  int32_t left;
  int32_t top;
  int32_t width;
  int32_t height;
  // How much larger than usual this screen shows text.
  double scale;
  // Red, green, blue and alpha, a byte each, row by row. Nothing shines through.
  uint8_t* pixels;
};

enum Null9ScreenshotFailure : int32_t {
  // Windows gave no picture.
  kNull9NoPicture = -1,
  // Null9's own windows can't be left out here, so there is no picture at all.
  kNull9OwnWindowsStay = -2,
};

// Gives the number of screens, or one of the failures. It waits for Windows, so never call it
// on the app's main thread, and never twice at the same time.
//
// If `test_peak` is not 0, every screen is taken as if it showed HDR, up to this many nits.
__declspec(dllexport) int32_t null9_screenshot_take(int32_t without_own_windows, float test_peak,
                                                    Null9Screen** screens);
__declspec(dllexport) void null9_screenshot_free(Null9Screen* screens, int32_t count);

}  // extern "C"
