#include "window_memory.h"

#include <flutter_windows.h>

#include <vector>

namespace {

using window_place::Rect;

constexpr wchar_t kKey[] = L"Software\\nullHybrid\\Null9";
constexpr wchar_t kValue[] = L"WindowPlace";

// Any number that Flutter and its plugins don't use for this window.
constexpr UINT_PTR kTimer = 0x4E39;

Rect ToRect(const RECT& rect) {
  return {rect.left, rect.top, rect.right - rect.left, rect.bottom - rect.top};
}

RECT ToRECT(const Rect& rect) {
  return {rect.left, rect.top, rect.left + rect.width, rect.top + rect.height};
}

MONITORINFO InfoOf(HMONITOR monitor) {
  MONITORINFO info = {sizeof(info)};
  GetMonitorInfo(monitor, &info);
  return info;
}

BOOL CALLBACK AddMonitor(HMONITOR monitor, HDC, LPRECT, LPARAM screens) {
  reinterpret_cast<std::vector<Rect>*>(screens)->push_back(
      ToRect(InfoOf(monitor).rcWork));
  return TRUE;
}

}  // namespace

void WindowMemory::Restore(HWND window) {
  Place place;
  DWORD size = sizeof(place);
  if (RegGetValue(HKEY_CURRENT_USER, kKey, kValue, RRF_RT_REG_BINARY, nullptr,
                  &place, &size) == ERROR_SUCCESS &&
      size == sizeof(place) && window_place::IsSane(place.rect) &&
      place.dpi >= 96 && place.dpi <= 960) {
    Rect rect = place.rect;
    // The person may have changed the scale of the monitor since.
    const RECT before = ToRECT(rect);
    const int dpi = static_cast<int>(FlutterDesktopGetDpiForMonitor(
        MonitorFromRect(&before, MONITOR_DEFAULTTONEAREST)));
    rect.width = MulDiv(rect.width, dpi, place.dpi);
    rect.height = MulDiv(rect.height, dpi, place.dpi);

    std::vector<Rect> screens;
    EnumDisplayMonitors(nullptr, nullptr, AddMonitor,
                        reinterpret_cast<LPARAM>(&screens));
    rect = window_place::Fit(rect, screens);
    Move(window, rect);
    start_.is_maximized = place.is_maximized != 0;
  }
  const int32_t is_maximized = start_.is_maximized;
  start_ = Read(window);
  start_.is_maximized = is_maximized;
  is_ready_ = true;
}

void WindowMemory::Move(HWND window, const Rect& rect) {
  // Twice, because Windows changes the size when a window comes to a monitor
  // with another scale.
  for (int i = 0; i < 2; i++) {
    SetWindowPos(window, nullptr, rect.left, rect.top, rect.width, rect.height,
                 SWP_NOZORDER | SWP_NOACTIVATE);
  }
}

void WindowMemory::Pause(HWND window) {
  if (!is_ready_) return;
  if (IsIconic(window)) {
    WINDOWPLACEMENT placement = {sizeof(placement)};
    GetWindowPlacement(window, &placement);
    before_ = Read(window);
    before_.rect = ToRect(placement.rcNormalPosition);
    before_.is_maximized = (placement.flags & WPF_RESTORETOMAXIMIZED) != 0;
  } else {
    before_ = Read(window);
    // It is not maximized before it is shown for the first time.
    if (before_.rect == start_.rect) before_.is_maximized = start_.is_maximized;
    Save(window);
  }
  is_ready_ = false;
}

void WindowMemory::Resume(HWND window) {
  if (is_ready_) return;
  Move(window, before_.rect);
  if (before_.is_maximized && IsWindowVisible(window) && !IsIconic(window)) {
    ShowWindow(window, SW_MAXIMIZE);
  }
  is_ready_ = true;
}

void WindowMemory::OnMessage(HWND window, UINT message, WPARAM wparam) {
  if (!is_ready_) return;
  switch (message) {
    case WM_WINDOWPOSCHANGED:
      // Before it is shown it is never maximized, so that would be forgotten.
      if (!IsWindowVisible(window)) break;
      // Once the window rests. Not only when it closes, because an update or
      // Windows may end the app without that.
      has_changed_ = true;
      SetTimer(window, kTimer, 500, nullptr);
      break;
    case WM_TIMER:
      if (wparam == kTimer) Save(window);
      break;
    case WM_ENDSESSION:
    case WM_DESTROY:
      Save(window);
      break;
  }
}

WindowMemory::Place WindowMemory::Read(HWND window) {
  Place place = {};
  place.dpi = static_cast<int32_t>(FlutterDesktopGetDpiForHWND(window));
  place.is_maximized = IsZoomed(window) != 0;
  if (!place.is_maximized) {
    // GetWindowPlacement would not say where a snapped window is.
    RECT rect = {};
    GetWindowRect(window, &rect);
    place.rect = ToRect(rect);
    return place;
  }

  WINDOWPLACEMENT placement = {sizeof(placement)};
  GetWindowPlacement(window, &placement);
  const MONITORINFO before = InfoOf(MonitorFromRect(
      &placement.rcNormalPosition, MONITOR_DEFAULTTONEAREST));
  // That rectangle leaves out a taskbar at the left or the top.
  place.rect = ToRect(placement.rcNormalPosition);
  place.rect.left += before.rcWork.left - before.rcMonitor.left;
  place.rect.top += before.rcWork.top - before.rcMonitor.top;
  // It can still be on the monitor where the window was before.
  const MONITORINFO now =
      InfoOf(MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST));
  place.rect = window_place::MoveBetween(place.rect, ToRect(before.rcMonitor),
                                         ToRect(now.rcMonitor));
  return place;
}

void WindowMemory::Save(HWND window) {
  KillTimer(window, kTimer);
  // A minimized window comes back where it was before that.
  if (!has_changed_ || IsIconic(window)) return;
  has_changed_ = false;
  const Place place = Read(window);
  // Someone who starts the app once without their second monitor gets the
  // window back there the next time, unless they moved it meanwhile.
  if (place.rect == start_.rect && place.is_maximized == start_.is_maximized) {
    return;
  }
  start_ = {};
  RegSetKeyValue(HKEY_CURRENT_USER, kKey, kValue, REG_BINARY, &place,
                 sizeof(place));
}
