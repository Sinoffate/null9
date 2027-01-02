// Takes real pictures of the screens, with windows of known colors on them.

#include <dwmapi.h>
#include <windows.h>

#include <algorithm>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <string>
#include <thread>

#include "screenshot.h"

namespace {

int failures = 0;

void Check(bool is_right, const std::string& what) {
  std::printf("%s  %s\n", is_right ? "ok   " : "WRONG", what.c_str());
  if (!is_right) failures++;
}

struct Picture {
  Null9Screen* screens = nullptr;
  int32_t count = 0;

  Picture(bool without_own_windows, float test_peak) {
    count = null9_screenshot_take(without_own_windows, test_peak, &screens);
  }
  ~Picture() {
    if (count > 0) null9_screenshot_free(screens, count);
  }
  Picture(const Picture&) = delete;
  Picture& operator=(const Picture&) = delete;

  // As red, green and blue, or -1 if it is on no screen.
  int At(int x, int y) const {
    for (int32_t i = 0; i < count; i++) {
      const Null9Screen& one = screens[i];
      const int column = x - one.left;
      const int row = y - one.top;
      if (column < 0 || row < 0 || column >= one.width || row >= one.height) continue;
      const uint8_t* pixel = one.pixels + (static_cast<size_t>(row) * one.width + column) * 4;
      return pixel[0] << 16 | pixel[1] << 8 | pixel[2];
    }
    return -1;
  }
};

bool IsClose(int got, int wanted, int may_differ) {
  if (got < 0) return false;
  for (const int shift : {16, 8, 0}) {
    if (std::abs((got >> shift & 255) - (wanted >> shift & 255)) > may_differ) return false;
  }
  return true;
}

std::string Hex(int color) {
  char text[16];
  std::snprintf(text, sizeof(text), "%06x", color);
  return text;
}

void Pump(int milliseconds) {
  const auto until = std::chrono::steady_clock::now() + std::chrono::milliseconds(milliseconds);
  while (std::chrono::steady_clock::now() < until) {
    MSG message;
    while (PeekMessageW(&message, nullptr, 0, 0, PM_REMOVE)) DispatchMessageW(&message);
    std::this_thread::sleep_for(std::chrono::milliseconds(5));
  }
}

constexpr int kColor = 0xC86414;  // 200, 100, 20.

HWND ShowWindowAt(int x, int y, int size) {
  WNDCLASSW about = {};
  about.lpfnWndProc = DefWindowProcW;
  about.hInstance = GetModuleHandleW(nullptr);
  about.lpszClassName = L"null9-screenshot-test";
  about.hbrBackground = CreateSolidBrush(RGB(200, 100, 20));
  RegisterClassW(&about);
  const HWND window =
      CreateWindowExW(WS_EX_TOPMOST | WS_EX_TOOLWINDOW, about.lpszClassName, L"", WS_POPUP, x, y,
                      size, size, nullptr, nullptr, about.hInstance, nullptr);
  ShowWindow(window, SW_SHOWNA);
  UpdateWindow(window);
  Pump(800);
  return window;
}

}  // namespace

int main() {
  SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
  std::setvbuf(stdout, nullptr, _IONBF, 0);
  const HWND window = ShowWindowAt(100, 100, 200);

  for (const float peak : {0.0f, 400.0f}) {
    const std::string way = peak > 0 ? "as if it showed HDR: " : "ordinary: ";
    // Windows converts to HDR and back.
    const int may_differ = peak > 0 ? 6 : 0;

    const Picture with(false, peak);
    Check(with.count == GetSystemMetrics(SM_CMONITORS),
          way + "all screens are there: " + std::to_string(with.count));
    if (with.count <= 0) continue;
    for (int32_t i = 0; i < with.count; i++) {
      const Null9Screen& one = with.screens[i];
      std::printf("       %ld, %ld: %ld x %ld, scale %.2f\n", static_cast<long>(one.left),
                  static_cast<long>(one.top), static_cast<long>(one.width),
                  static_cast<long>(one.height), one.scale);
    }
    const Null9Screen& first = with.screens[0];
    Check(first.width > 0 && first.height > 0 && first.scale >= 1, way + "its size is known");
    Check(first.pixels[3] == 255, way + "nothing shines through");
    const int got = with.At(200, 200);
    Check(IsClose(got, kColor, may_differ), way + "the window has its color: " + Hex(got));
    Check(IsClose(with.At(101, 101), kColor, may_differ) &&
              IsClose(with.At(298, 298), kColor, may_differ) &&
              !IsClose(with.At(98, 200), kColor, may_differ) &&
              !IsClose(with.At(301, 200), kColor, may_differ),
          way + "the window is where it should be");

    const Picture without(true, peak);
    Check(without.count == with.count, way + "all screens are there without own windows");
    const int behind = without.At(200, 200);
    Check(behind >= 0 && !IsClose(behind, kColor, 20),
          way + "the window is left out: " + Hex(behind));
    DWORD affinity = 99;
    GetWindowDisplayAffinity(window, &affinity);
    Check(affinity == WDA_NONE, way + "the window can be captured again");
  }

  DestroyWindow(window);
  std::printf(failures ? "\n%d failed\n" : "\nAll right\n", failures);
  return failures ? 1 : 0;
}
