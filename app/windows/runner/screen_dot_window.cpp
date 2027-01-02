#include "screen_dot_window.h"

#include <dwmapi.h>
#include <objidl.h>
#include <shellscalingapi.h>

#include <algorithm>
#include <cmath>

// Its headers need these two, which NOMINMAX takes away.
namespace Gdiplus {
using std::max;
using std::min;
}  // namespace Gdiplus
#include <gdiplus.h>

#ifndef WDA_EXCLUDEFROMCAPTURE
#define WDA_EXCLUDEFROMCAPTURE 0x11
#endif

namespace {

using screen_dot::Area;
using screen_dot::Spot;

constexpr wchar_t kClass[] = L"Null9ScreenDot";
constexpr UINT_PTR kTimer = 1;
constexpr UINT kTickMs = 40;

// The first Windows that can leave a window out of every picture. An older one
// makes it black there instead.
constexpr DWORD kFirstBuild = 19041;

bool CanHideFromCapture() {
  using Version = LONG(WINAPI*)(OSVERSIONINFOW*);
  const HMODULE system = GetModuleHandleW(L"ntdll.dll");
  const auto get = reinterpret_cast<Version>(reinterpret_cast<void*>(
      system ? GetProcAddress(system, "RtlGetVersion") : nullptr));
  OSVERSIONINFOW version = {};
  version.dwOSVersionInfoSize = sizeof(version);
  return get && get(&version) == 0 && version.dwBuildNumber >= kFirstBuild;
}

Area AreaOf(const RECT& rect) {
  return {static_cast<int32_t>(rect.left), static_cast<int32_t>(rect.top),
          static_cast<int32_t>(rect.right - rect.left),
          static_cast<int32_t>(rect.bottom - rect.top)};
}

// What of the screen is in the picture now. Empty if it can't be seen.
std::optional<Area> FindArea(const ScreenDotWindow::Target& target) {
  if (!target.is_window) {
    DISPLAY_DEVICEW device = {};
    device.cb = sizeof(device);
    if (target.id < 0 || target.id > 255 ||
        !EnumDisplayDevicesW(nullptr, static_cast<DWORD>(target.id), &device,
                             0) ||
        !(device.StateFlags & DISPLAY_DEVICE_ACTIVE)) {
      return std::nullopt;
    }
    DEVMODEW mode = {};
    mode.dmSize = sizeof(mode);
    if (!EnumDisplaySettingsExW(device.DeviceName, ENUM_CURRENT_SETTINGS, &mode,
                                0)) {
      return std::nullopt;
    }
    return Area{static_cast<int32_t>(mode.dmPosition.x),
                static_cast<int32_t>(mode.dmPosition.y),
                static_cast<int32_t>(mode.dmPelsWidth),
                static_cast<int32_t>(mode.dmPelsHeight)};
  }
  const HWND window = reinterpret_cast<HWND>(static_cast<INT_PTR>(target.id));
  if (!IsWindowVisible(window) || IsIconic(window)) return std::nullopt;
  RECT rect = {};
  // Without the invisible edge, which is not in the picture either.
  if (FAILED(DwmGetWindowAttribute(window, DWMWA_EXTENDED_FRAME_BOUNDS, &rect,
                                   sizeof(rect))) &&
      !GetWindowRect(window, &rect)) {
    return std::nullopt;
  }
  if (IsZoomed(window)) {
    MONITORINFO monitor = {};
    monitor.cbSize = sizeof(monitor);
    RECT inside = {};
    if (GetMonitorInfoW(MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST),
                        &monitor) &&
        IntersectRect(&inside, &rect, &monitor.rcMonitor)) {
      rect = inside;
    }
  }
  if (IsRectEmpty(&rect)) return std::nullopt;
  return AreaOf(rect);
}

// The size of text on the screen around |spot|. 1 is 100 %.
double ScaleAt(const Spot& spot) {
  UINT x = 96, y = 96;
  GetDpiForMonitor(MonitorFromPoint({spot.x, spot.y}, MONITOR_DEFAULTTONEAREST),
                   MDT_EFFECTIVE_DPI, &x, &y);
  return x / 96.0;
}

bool Fades() {
  BOOL is_on = TRUE;
  SystemParametersInfoW(SPI_GETCLIENTAREAANIMATION, 0, &is_on, 0);
  return is_on != FALSE;
}

void DrawRing(Gdiplus::Graphics& canvas, const Gdiplus::PointF& middle,
              double radius, double width, double scale) {
  const auto circle = [&](const Gdiplus::Color& colour, double thickness) {
    Gdiplus::Pen pen(colour, static_cast<float>(thickness * scale));
    const auto r = static_cast<float>(radius * scale);
    canvas.DrawEllipse(&pen, middle.X - r, middle.Y - r, 2 * r, 2 * r);
  };
  circle(Gdiplus::Color(255, 10, 26, 30), width + 3);
  circle(Gdiplus::Color(255, 255, 255, 255), width);
}

}  // namespace

ScreenDotWindow::~ScreenDotWindow() {
  if (window_) DestroyWindow(window_);
  if (gdiplus_) Gdiplus::GdiplusShutdown(gdiplus_);
}

bool ScreenDotWindow::Create() {
  if (window_) return true;
  if (cannot_hide_ || !CanHideFromCapture()) return false;
  if (!gdiplus_) {
    Gdiplus::GdiplusStartupInput input;
    if (Gdiplus::GdiplusStartup(&gdiplus_, &input, nullptr) != Gdiplus::Ok) {
      gdiplus_ = 0;
      return false;
    }
  }
  const HINSTANCE instance = GetModuleHandleW(nullptr);
  WNDCLASSW about = {};
  about.lpfnWndProc = OnMessage;
  about.hInstance = instance;
  about.lpszClassName = kClass;
  RegisterClassW(&about);
  window_ = CreateWindowExW(
      WS_EX_LAYERED | WS_EX_TRANSPARENT | WS_EX_TOPMOST | WS_EX_TOOLWINDOW |
          WS_EX_NOACTIVATE,
      kClass, L"", WS_POPUP, 0, 0, 1, 1, nullptr, nullptr, instance, this);
  if (!window_) return false;
  // Before it is shown for the first time. Otherwise viewers would see it twice.
  DWORD affinity = 0;
  if (SetWindowDisplayAffinity(window_, WDA_EXCLUDEFROMCAPTURE) &&
      GetWindowDisplayAffinity(window_, &affinity) &&
      affinity == WDA_EXCLUDEFROMCAPTURE) {
    return true;
  }
  DestroyWindow(window_);
  window_ = nullptr;
  cannot_hide_ = true;
  return false;
}

bool ScreenDotWindow::Show(const Target& target, double x, double y,
                           bool is_pressed, const std::wstring& name) {
  if (!screen_dot::IsSane(x) || !screen_dot::IsSane(y) || !Create()) {
    Hide();
    return false;
  }
  target_ = target;
  x_ = x;
  y_ = y;
  name_ = name;
  moved_at_ = GetTickCount64();
  if (is_pressed) pressed_at_ = moved_at_;
  SetTimer(window_, kTimer, kTickMs, nullptr);
  return Update();
}

void ScreenDotWindow::Hide() {
  pressed_at_ = std::nullopt;
  if (!window_) return;
  KillTimer(window_, kTimer);
  ShowWindow(window_, SW_HIDE);
}

bool ScreenDotWindow::Update() {
  const ULONGLONG now = GetTickCount64();
  const uint8_t opacity = screen_dot::Opacity(now - moved_at_, Fades());
  if (opacity == 0) {
    Hide();
    return false;
  }
  const bool is_pressed =
      pressed_at_ && now - *pressed_at_ < screen_dot::kPressedMs;
  // A window can move or go meanwhile.
  const std::optional<Area> area = FindArea(target_);
  if (!area || !Draw(*area, opacity, is_pressed)) {
    ShowWindow(window_, SW_HIDE);
    return false;
  }
  // Another window may have gone over it.
  return SetWindowPos(window_, HWND_TOPMOST, 0, 0, 0, 0,
                      SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE |
                          SWP_NOOWNERZORDER | SWP_SHOWWINDOW) != FALSE;
}

bool ScreenDotWindow::Draw(const Area& area, uint8_t opacity, bool is_pressed) {
  using namespace Gdiplus;
  const Spot dot = screen_dot::Find(area, x_, y_);
  const double scale = ScaleAt(dot);
  const auto px = [scale](double size) {
    return static_cast<int32_t>(std::lround(size * scale));
  };

  const HDC screen = GetDC(nullptr);
  const HDC memory = CreateCompatibleDC(screen);
  const FontFamily family(L"Segoe UI");
  const Font font(&family, static_cast<float>(14 * scale), FontStyleBold,
                  UnitPixel);
  StringFormat format(StringFormatFlagsNoWrap);
  format.SetTrimming(StringTrimmingEllipsisCharacter);
  format.SetAlignment(StringAlignmentCenter);
  format.SetLineAlignment(StringAlignmentCenter);
  int32_t name_width = 0;
  const int32_t name_height = px(24);
  {
    Graphics canvas(memory);
    RectF box;
    canvas.MeasureString(name_.c_str(), -1, &font,
                         RectF(0, 0, static_cast<float>(px(200)),
                               static_cast<float>(name_height)),
                         &format, &box);
    name_width = static_cast<int32_t>(std::ceil(box.Width)) + px(14);
  }
  const Spot name =
      screen_dot::FindName(area, dot, name_width, name_height, scale);

  // The dot is in the middle of the window, so that the name fits on any side.
  const int32_t half_width = std::max(px(34), px(16) + name_width);
  const int32_t half_height = std::max(px(34), px(20) + name_height);
  const int32_t width = 2 * half_width, height = 2 * half_height;
  BITMAPINFO info = {};
  info.bmiHeader.biSize = sizeof(info.bmiHeader);
  info.bmiHeader.biWidth = width;
  info.bmiHeader.biHeight = -height;
  info.bmiHeader.biPlanes = 1;
  info.bmiHeader.biBitCount = 32;
  void* pixels = nullptr;
  const HBITMAP bitmap =
      CreateDIBSection(screen, &info, DIB_RGB_COLORS, &pixels, nullptr, 0);
  BOOL is_drawn = FALSE;
  if (bitmap) {
    const HGDIOBJ previous = SelectObject(memory, bitmap);
    {
      Bitmap target(width, height, width * 4, PixelFormat32bppPARGB,
                    static_cast<BYTE*>(pixels));
      Graphics canvas(&target);
      canvas.SetSmoothingMode(SmoothingModeAntiAlias);
      canvas.SetTextRenderingHint(TextRenderingHintAntiAlias);
      const PointF middle(static_cast<float>(half_width),
                          static_cast<float>(half_height));
      DrawRing(canvas, middle, is_pressed ? 28 : 17, 3, scale);
      DrawRing(canvas, middle, 7, 2.5, scale);
      const SolidBrush blue(Color(255, 47, 107, 255));
      const auto r = static_cast<float>(6 * scale);
      canvas.FillEllipse(&blue, middle.X - r, middle.Y - r, 2 * r, 2 * r);
      const RectF box(middle.X + static_cast<float>(name.x),
                      middle.Y + static_cast<float>(name.y),
                      static_cast<float>(name_width),
                      static_cast<float>(name_height));
      const SolidBrush dark(Color(255, 10, 26, 30));
      const SolidBrush white(Color(255, 255, 255, 255));
      canvas.FillRectangle(&dark, box);
      canvas.DrawString(name_.c_str(), -1, &font, box, &format, &white);
    }
    SIZE size = {width, height};
    POINT origin = {0, 0};
    POINT place = {dot.x - half_width, dot.y - half_height};
    BLENDFUNCTION blend = {AC_SRC_OVER, 0, opacity, AC_SRC_ALPHA};
    is_drawn = UpdateLayeredWindow(window_, screen, &place, &size, memory,
                                   &origin, 0, &blend, ULW_ALPHA);
    SelectObject(memory, previous);
    DeleteObject(bitmap);
  }
  DeleteDC(memory);
  ReleaseDC(nullptr, screen);
  return is_drawn != FALSE;
}

LRESULT CALLBACK ScreenDotWindow::OnMessage(HWND window, UINT message,
                                            WPARAM wparam, LPARAM lparam) {
  if (message == WM_NCCREATE) {
    const auto* about = reinterpret_cast<CREATESTRUCTW*>(lparam);
    SetWindowLongPtrW(window, GWLP_USERDATA,
                      reinterpret_cast<LONG_PTR>(about->lpCreateParams));
  } else if (message == WM_TIMER && wparam == kTimer) {
    const auto dot = reinterpret_cast<ScreenDotWindow*>(
        GetWindowLongPtrW(window, GWLP_USERDATA));
    if (dot) dot->Update();
    return 0;
  } else if (message == WM_NCHITTEST) {
    return HTTRANSPARENT;
  }
  return DefWindowProcW(window, message, wparam, lparam);
}
