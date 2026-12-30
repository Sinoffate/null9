#include "window_frame.h"

#include <commctrl.h>
#include <dwmapi.h>
#include <flutter/standard_method_codec.h>
#include <flutter_windows.h>
#include <shellapi.h>
#include <windowsx.h>

namespace {

// Since Windows 11. Older ones refuse it, and nothing changes.
constexpr DWORD kBorderColour = 34;
constexpr COLORREF kUsualColour = 0xFFFFFFFF;

int Dpi(HWND window) {
  return static_cast<int>(FlutterDesktopGetDpiForHWND(window));
}

// How far the edges reach that resize the window. A maximized window sticks out of the
// screen by as much.
int EdgeOf(HWND window) {
  const UINT dpi = static_cast<UINT>(Dpi(window));
  return GetSystemMetricsForDpi(SM_CYSIZEFRAME, dpi) +
         GetSystemMetricsForDpi(SM_CXPADDEDBORDER, dpi);
}

// Whether a taskbar that hides itself is at this edge of the monitor.
bool HasHiddenBar(UINT edge, const RECT& monitor) {
  APPBARDATA about = {sizeof(about)};
  about.uEdge = edge;
  about.rc = monitor;
  return SHAppBarMessage(ABM_GETAUTOHIDEBAREX, &about) != 0;
}

}  // namespace

void WindowFrame::Start(HWND window, HWND view,
                        flutter::BinaryMessenger* messenger) {
  window_ = window;
  view_ = view;
  SetWindowSubclass(view_, ViewProc, 0, reinterpret_cast<DWORD_PTR>(this));
  channel_ = std::make_unique<flutter::MethodChannel<Value>>(
      messenger, "null9/frame",
      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler(
      [this](const auto& call, auto result) { Answer(call, std::move(result)); });
}

void WindowFrame::Stop() {
  if (view_) RemoveWindowSubclass(view_, ViewProc, 0);
  view_ = nullptr;
  window_ = nullptr;
  channel_ = nullptr;
}

// The view covers the title bar, so it has to let the mouse through to the window there.
LRESULT CALLBACK WindowFrame::ViewProc(HWND view, UINT message, WPARAM wparam,
                                       LPARAM lparam, UINT_PTR id,
                                       DWORD_PTR data) {
  if (message == WM_NCHITTEST) {
    const auto* self = reinterpret_cast<WindowFrame*>(data);
    if (self->IsDrawn() && self->PartAt(lparam) != HTCLIENT) {
      return HTTRANSPARENT;
    }
  }
  if (message == WM_NCDESTROY) RemoveWindowSubclass(view, ViewProc, id);
  return DefSubclassProc(view, message, wparam, lparam);
}

void WindowFrame::Answer(const flutter::MethodCall<Value>& call,
                         std::unique_ptr<flutter::MethodResult<Value>> result) {
  if (call.method_name() == "set") {
    const auto& about = std::get<flutter::EncodableMap>(*call.arguments());
    is_on_ = std::get<bool>(about.at(Value("isOn")));
    height_ = std::get<int32_t>(about.at(Value("height")));
    button_width_ = std::get<int32_t>(about.at(Value("buttonWidth")));
    // As 0xRRGGBB, and Windows wants it the other way round.
    const int32_t border = std::get<int32_t>(about.at(Value("border")));
    const COLORREF colour =
        is_on_ ? RGB(border >> 16 & 0xFF, border >> 8 & 0xFF, border & 0xFF)
               : kUsualColour;
    DwmSetWindowAttribute(window_, kBorderColour, &colour, sizeof(colour));
    // Asks for the client area again.
    SetWindowPos(window_, nullptr, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE |
                     SWP_FRAMECHANGED);
    is_maximized_ = IsZoomed(window_) != 0;
    is_active_ = GetForegroundWindow() == window_;
    TellState();
  } else if (call.method_name() == "minimize") {
    // As the buttons of Windows do it, so that the tray hears of it too.
    PostMessage(window_, WM_SYSCOMMAND, SC_MINIMIZE, 0);
  } else if (call.method_name() == "maximize") {
    PostMessage(window_, WM_SYSCOMMAND,
                IsZoomed(window_) ? SC_RESTORE : SC_MAXIMIZE, 0);
  } else if (call.method_name() == "close") {
    PostMessage(window_, WM_SYSCOMMAND, SC_CLOSE, 0);
  } else {
    result->NotImplemented();
    return;
  }
  result->Success();
}

bool WindowFrame::IsDrawn() const {
  return is_on_ &&
         (GetWindowLongPtr(window_, GWL_STYLE) & WS_CAPTION) == WS_CAPTION;
}

void WindowFrame::SetClientArea(RECT& area, const RECT& window) const {
  if (!IsZoomed(window_)) return;
  // The rest of a maximized window is outside of the screen.
  area.top += EdgeOf(window_);
  MONITORINFO info = {sizeof(info)};
  if (!GetMonitorInfo(MonitorFromRect(&window, MONITOR_DEFAULTTONEAREST),
                      &info)) {
    return;
  }
  // Such a taskbar only comes back if the window leaves it a line to point at.
  constexpr int kLine = 2;
  if (HasHiddenBar(ABE_TOP, info.rcMonitor)) area.top += kLine;
  if (HasHiddenBar(ABE_LEFT, info.rcMonitor)) area.left += kLine;
  if (HasHiddenBar(ABE_RIGHT, info.rcMonitor)) area.right -= kLine;
  if (HasHiddenBar(ABE_BOTTOM, info.rcMonitor)) area.bottom -= kLine;
}

// DefWindowProc looks for a title bar itself before it opens the menu, and finds none.
void WindowFrame::ShowMenu(LPARAM place) const {
  const HWND window = window_;
  HMENU menu = GetSystemMenu(window, FALSE);
  if (!menu) return;
  const bool is_maximized = IsZoomed(window) != 0;
  const auto allow = [menu](UINT item, bool is_allowed) {
    EnableMenuItem(menu, item,
                   MF_BYCOMMAND | (is_allowed ? MF_ENABLED : MF_GRAYED));
  };
  allow(SC_RESTORE, is_maximized);
  allow(SC_MOVE, !is_maximized);
  allow(SC_SIZE, !is_maximized);
  allow(SC_MINIMIZE, true);
  allow(SC_MAXIMIZE, !is_maximized);
  SetMenuDefaultItem(menu, SC_CLOSE, FALSE);
  const UINT side =
      GetSystemMetrics(SM_MENUDROPALIGNMENT) ? TPM_RIGHTALIGN : TPM_LEFTALIGN;
  const int chosen = TrackPopupMenuEx(
      menu, side | TPM_RIGHTBUTTON | TPM_RETURNCMD, GET_X_LPARAM(place),
      GET_Y_LPARAM(place), window, nullptr);
  // As Windows does it, so that the tray hears of it too.
  if (chosen != 0) PostMessage(window, WM_SYSCOMMAND, chosen, 0);
}

LRESULT WindowFrame::PartAt(LPARAM place) const {
  POINT point = {GET_X_LPARAM(place), GET_Y_LPARAM(place)};
  ScreenToClient(window_, &point);
  RECT client;
  GetClientRect(window_, &client);
  const int dpi = Dpi(window_);
  if (!PtInRect(&client, point) || point.y >= MulDiv(height_, dpi, 96)) {
    return HTCLIENT;
  }
  const int width = MulDiv(button_width_, dpi, 96);
  // Above the buttons it is thinner, because they need the place.
  const int edge = point.x >= client.right - 3 * width ? MulDiv(3, dpi, 96)
                                                       : EdgeOf(window_);
  if (!IsZoomed(window_) && point.y < edge) {
    const int corner = 2 * EdgeOf(window_);
    if (point.x < corner) return HTTOPLEFT;
    if (point.x >= client.right - corner) return HTTOPRIGHT;
    return HTTOP;
  }
  // From the right: close, maximize, minimize.
  switch ((client.right - 1 - point.x) / width) {
    case 0:
    case 2:
      return HTCLIENT;
    case 1:
      // This one makes Windows 11 offer its layouts.
      return HTMAXBUTTON;
    default:
      return HTCAPTION;
  }
}

std::optional<LRESULT> WindowFrame::OnMessage(UINT message, WPARAM wparam,
                                              LPARAM lparam) {
  if (!channel_) return std::nullopt;
  switch (message) {
    case WM_SIZE:
      if (wparam != SIZE_MINIMIZED &&
          is_maximized_ != (wparam == SIZE_MAXIMIZED)) {
        is_maximized_ = wparam == SIZE_MAXIMIZED;
        TellState();
      }
      return std::nullopt;
    case WM_ACTIVATE:
      if (is_active_ != (LOWORD(wparam) != WA_INACTIVE)) {
        is_active_ = !is_active_;
        TellState();
      }
      return std::nullopt;
  }

  if (!IsDrawn()) return std::nullopt;
  switch (message) {
    case WM_NCCALCSIZE: {
      // The first thing in the longer form is the same rectangle.
      RECT& area = *reinterpret_cast<RECT*>(lparam);
      const RECT window = area;
      // Leaves the edges at the sides and at the bottom, which resize the window.
      const LRESULT result = DefWindowProc(window_, message, wparam, lparam);
      area.top = window.top;
      SetClientArea(area, window);
      return result;
    }
    case WM_NCHITTEST: {
      const LRESULT part = DefWindowProc(window_, message, wparam, lparam);
      return part == HTCLIENT ? PartAt(lparam) : part;
    }
    // Windows would draw its own old button here.
    case WM_NCLBUTTONDOWN:
    case WM_NCLBUTTONDBLCLK:
      if (wparam != HTMAXBUTTON) break;
      SetButton(Button::kPressed);
      return 0;
    case WM_NCLBUTTONUP:
      if (wparam != HTMAXBUTTON) break;
      if (button_ == Button::kPressed) {
        PostMessage(window_, WM_SYSCOMMAND,
                    IsZoomed(window_) ? SC_RESTORE : SC_MAXIMIZE, 0);
      }
      SetButton(Button::kIdle);
      return 0;
    case WM_NCRBUTTONUP:
      if (wparam != HTCAPTION) break;
      ShowMenu(lparam);
      return 0;
    case WM_NCMOUSEMOVE:
      if (wparam != HTMAXBUTTON) {
        SetButton(Button::kIdle);
      } else if (button_ == Button::kIdle) {
        SetButton(Button::kHovered);
        TRACKMOUSEEVENT track = {sizeof(track), TME_LEAVE | TME_NONCLIENT,
                                 window_, 0};
        TrackMouseEvent(&track);
      }
      break;
    case WM_NCMOUSELEAVE:
      SetButton(Button::kIdle);
      break;
  }
  return std::nullopt;
}

void WindowFrame::SetButton(Button button) {
  if (button == button_) return;
  button_ = button;
  channel_->InvokeMethod(
      "maximizeButton", std::make_unique<Value>(static_cast<int32_t>(button)));
}

void WindowFrame::TellState() {
  channel_->InvokeMethod("state",
                         std::make_unique<Value>(flutter::EncodableMap{
                             {Value("isMaximized"), Value(is_maximized_)},
                             {Value("isActive"), Value(is_active_)},
                         }));
}
