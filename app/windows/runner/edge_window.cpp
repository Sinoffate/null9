#include "edge_window.h"

#include <flutter_windows.h>

#include "../../native/window_place.h"

namespace {

// Any number that Flutter, its plugins and WindowMemory don't use for this window.
constexpr UINT_PTR kTimer = 0x4E3A;

}  // namespace

void EdgeWindow::Set(HWND window, const EdgePlace& place) {
  place_ = place;
  if (!is_on_) {
    memory_.Pause(window);
    MONITORINFO info = {sizeof(info)};
    GetMonitorInfo(MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST), &info);
    middle_ = {(info.rcMonitor.left + info.rcMonitor.right) / 2,
               (info.rcMonitor.top + info.rcMonitor.bottom) / 2};
    is_on_ = true;
    if (IsZoomed(window)) ShowWindow(window, SW_RESTORE);
    style_ = GetWindowLongPtr(window, GWL_STYLE);
    // It can still be minimized from the taskbar.
    SetWindowLongPtr(window, GWL_STYLE,
                     (GetWindowLongPtr(window, GWL_STYLE) &
                      ~static_cast<LONG_PTR>(WS_OVERLAPPEDWINDOW)) |
                         WS_POPUP | WS_SYSMENU | WS_MINIMIZEBOX);
    SetWindowPos(window, HWND_TOPMOST, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_FRAMECHANGED);
  }
  Place(window);
}

void EdgeWindow::End(HWND window) {
  if (!is_on_) return;
  is_on_ = false;
  SetWindowRgn(window, nullptr, TRUE);
  KillTimer(window, kTimer);
  // What changed meanwhile, such as whether it is visible, stays.
  constexpr LONG_PTR kFrame = WS_OVERLAPPEDWINDOW | WS_POPUP;
  SetWindowLongPtr(
      window, GWL_STYLE,
      (GetWindowLongPtr(window, GWL_STYLE) & ~kFrame) | (style_ & kFrame));
  SetWindowPos(
      window, HWND_NOTOPMOST, 0, 0, 0, 0,
      SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_FRAMECHANGED);
  memory_.Resume(window);
}

void EdgeWindow::Place(HWND window) {
  // Once it is back, WM_SIZE comes.
  if (IsIconic(window)) return;
  // The nearest one, if that monitor is gone.
  HMONITOR monitor = MonitorFromPoint(middle_, MONITOR_DEFAULTTONEAREST);
  MONITORINFO info = {sizeof(info)};
  if (!GetMonitorInfo(monitor, &info)) return;
  const RECT& work = info.rcWork;
  const int dpi = static_cast<int>(FlutterDesktopGetDpiForMonitor(monitor));
  const int width = MulDiv(place_.width, dpi, 96);
  const window_place::Rect bar = window_place::AtEdge(
      {work.left, work.top, work.right - work.left, work.bottom - work.top},
      width, place_.is_left);
  SetWindowPos(window, HWND_TOPMOST, bar.left, bar.top, bar.width, bar.height,
               SWP_NOACTIVATE);
  Shape(window, bar.width, bar.height, dpi);
}

// Cuts off what is below the panel, so that the game shows there and gets the mouse.
void EdgeWindow::Shape(HWND window, int width, int height, int dpi) {
  const int bar = MulDiv(place_.bar_width, dpi, 96);
  const int panel = MulDiv(place_.panel_height, dpi, 96);
  if (panel <= 0 || panel >= height || bar >= width) {
    SetWindowRgn(window, nullptr, TRUE);
    return;
  }
  HRGN all = place_.is_left ? CreateRectRgn(0, 0, bar, height)
                            : CreateRectRgn(width - bar, 0, width, height);
  HRGN beside = CreateRectRgn(0, 0, width, panel);
  CombineRgn(all, all, beside, RGN_OR);
  DeleteObject(beside);
  // The window owns it from here on.
  if (!SetWindowRgn(window, all, TRUE)) DeleteObject(all);
}

std::optional<LRESULT> EdgeWindow::OnMessage(HWND window, UINT message,
                                             WPARAM wparam) {
  if (!is_on_) return std::nullopt;
  switch (message) {
    case WM_MOUSEACTIVATE:
      if (!place_.takes_keys) return MA_NOACTIVATE;
      break;
    case WM_SIZE:
      if (wparam != SIZE_RESTORED) break;
      [[fallthrough]];
    case WM_DISPLAYCHANGE:
    case WM_DPICHANGED:
    case WM_SETTINGCHANGE:
      // Later, because the window itself answers some of these by moving. Placing it where
      // it is already sends no other WM_SIZE.
      SetTimer(window, kTimer, 200, nullptr);
      break;
    case WM_TIMER:
      if (wparam != kTimer) break;
      KillTimer(window, kTimer);
      Place(window);
      return 0;
  }
  return std::nullopt;
}
