// Tests the dot on the real screen of Windows, with a real window. Build it in a Visual
// Studio prompt with:
// cl /std:c++17 /EHsc /DUNICODE /DNOMINMAX app\native\test\screen_dot_window_test.cpp
//    app\windows\runner\screen_dot_window.cpp user32.lib gdi32.lib gdiplus.lib dwmapi.lib shcore.lib
#include <cstdio>

#include "../../windows/runner/screen_dot_window.h"

static int failures = 0;

static void Expect(const char* what, bool is_right) {
  std::printf("%s: %s\n", what, is_right ? "right" : "WRONG");
  if (!is_right) failures++;
}

static void Wait(DWORD milliseconds) {
  const ULONGLONG until = GetTickCount64() + milliseconds;
  while (GetTickCount64() < until) {
    MSG message;
    while (PeekMessageW(&message, nullptr, 0, 0, PM_REMOVE)) {
      DispatchMessageW(&message);
    }
    Sleep(5);
  }
}

// What a screen capture sees at |place|.
static COLORREF Captured(POINT place) {
  const HDC screen = GetDC(nullptr);
  const HDC memory = CreateCompatibleDC(screen);
  const HBITMAP bitmap = CreateCompatibleBitmap(screen, 1, 1);
  const HGDIOBJ previous = SelectObject(memory, bitmap);
  BitBlt(memory, 0, 0, 1, 1, screen, place.x, place.y, SRCCOPY | CAPTUREBLT);
  const COLORREF colour = GetPixel(memory, 0, 0);
  SelectObject(memory, previous);
  DeleteObject(bitmap);
  DeleteDC(memory);
  ReleaseDC(nullptr, screen);
  return colour;
}

static POINT MiddleOf(HWND window) {
  RECT rect = {};
  GetWindowRect(window, &rect);
  return {(rect.left + rect.right) / 2, (rect.top + rect.bottom) / 2};
}

static bool IsNear(POINT a, LONG x, LONG y) {
  return a.x >= x - 1 && a.x <= x + 1 && a.y >= y - 1 && a.y <= y + 1;
}

int main() {
  SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
  // What is shared. It lies over whatever else is open.
  const HWND shared = CreateWindowExW(
      WS_EX_TOPMOST, L"STATIC", L"", WS_POPUP | WS_VISIBLE | SS_NOTIFY, 100, 80, 600, 400,
      nullptr, nullptr, GetModuleHandleW(nullptr), nullptr);
  Wait(300);

  ScreenDotWindow dot;
  const ScreenDotWindow::Target window = {
      static_cast<int64_t>(reinterpret_cast<INT_PTR>(shared)), true};
  Expect("it can be shown", dot.Show(window, 0.5, 0.5, false, L"Tess"));
  Wait(200);
  const HWND own = dot.window();
  Expect("it is seen", own && IsWindowVisible(own));
  Expect("it is at the place in the window", IsNear(MiddleOf(own), 400, 280));
  Expect("the mouse goes through it", WindowFromPoint({400, 280}) == shared);
  Expect("it has no keyboard", GetForegroundWindow() != own);

  const COLORREF blue = RGB(47, 107, 255);
  Expect("it is not in a picture of the screen",
         Captured({400, 280}) != blue);
  // Shows that the line above would notice.
  SetWindowDisplayAffinity(own, WDA_NONE);
  Wait(200);
  Expect("it is drawn there", Captured({400, 280}) == blue);
  SetWindowDisplayAffinity(own, 0x11);

  SetWindowPos(shared, nullptr, 200, 180, 0, 0, SWP_NOSIZE | SWP_NOZORDER);
  Wait(200);
  Expect("it moves with the window", IsNear(MiddleOf(own), 500, 380));

  // The first screen that is in use.
  for (int64_t id = 0; id < 8; id++) {
    DISPLAY_DEVICEW device = {};
    device.cb = sizeof(device);
    DEVMODEW mode = {};
    mode.dmSize = sizeof(mode);
    if (!EnumDisplayDevicesW(nullptr, static_cast<DWORD>(id), &device, 0) ||
        !(device.StateFlags & DISPLAY_DEVICE_ACTIVE) ||
        !EnumDisplaySettingsExW(device.DeviceName, ENUM_CURRENT_SETTINGS, &mode,
                                0)) {
      continue;
    }
    dot.Show({id, false}, 0.25, 0.75, true, L"Tess");
    Wait(100);
    const auto right = static_cast<LONG>(mode.dmPelsWidth / 4);
    const auto down = static_cast<LONG>(mode.dmPelsHeight * 3 / 4);
    Expect("it is at the place on the screen",
           IsNear(MiddleOf(own), mode.dmPosition.x + right,
                  mode.dmPosition.y + down));
    break;
  }

  Expect("a place outside is refused",
         !dot.Show(window, 1.5, 0.5, false, L"Tess") && !IsWindowVisible(own));
  ShowWindow(shared, SW_HIDE);
  Expect("it says that a window is out of sight",
         !dot.Show(window, 0.5, 0.5, false, L"Tess") && !IsWindowVisible(own));
  ShowWindow(shared, SW_SHOWNOACTIVATE);
  Expect("it comes back with the window",
         dot.Show(window, 0.5, 0.5, false, L"Tess") && IsWindowVisible(own));
  DestroyWindow(shared);
  Wait(200);
  Expect("it goes with the window", !IsWindowVisible(own));
  dot.Show({0, false}, 0.5, 0.5, false, L"Tess");
  Wait(3300);
  Expect("it goes away by itself", !IsWindowVisible(own));
  return failures == 0 ? 0 : 1;
}
