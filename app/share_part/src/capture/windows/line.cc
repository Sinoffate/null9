#include "line.h"

#include <algorithm>
#include <array>
#include <mutex>
#include <optional>
#include <thread>

namespace {

// From WinUser.h of a newer Windows than the program needs. Older ones refuse it.
constexpr DWORD kLeftOutOfCaptures = 0x11;

// The first is next to the part, and the second around that. So it shows on light and dark.
constexpr COLORREF kBright = RGB(255, 208, 64);
constexpr COLORREF kDark = RGB(10, 20, 24);
constexpr int kBrightWidth = 3;
constexpr int kWidth = 5;

constexpr wchar_t kClass[] = L"Null9PartLine";
constexpr wchar_t kWords[] = L"Viewers see what is inside";
// Tells the thread of the windows that there is something new to show.
constexpr UINT kLookAgain = WM_APP + 1;

enum Side { kAbove, kBelow, kLeft, kRight, kLabel, kCount };

// Runs as long as it exists with the coordinates of the real pixels.
class RealPixels {
 public:
  RealPixels()
      : before_(SetThreadDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2)) {}
  ~RealPixels() { SetThreadDpiAwarenessContext(before_); }
  RealPixels(const RealPixels&) = delete;
  RealPixels& operator=(const RealPixels&) = delete;

 private:
  const DPI_AWARENESS_CONTEXT before_;
};

void Paint(HWND window) {
  PAINTSTRUCT paint = {};
  const HDC paper = BeginPaint(window, &paint);
  RECT all = {};
  GetClientRect(window, &all);
  const auto fill = [paper](const RECT& place, COLORREF color) {
    SetDCBrushColor(paper, color);
    FillRect(paper, &place, static_cast<HBRUSH>(GetStockObject(DC_BRUSH)));
  };
  fill(all, kDark);
  const auto side = static_cast<Side>(GetWindowLongPtrW(window, GWLP_USERDATA));
  RECT bright = all;
  const int rest = kWidth - kBrightWidth;
  switch (side) {
    case kAbove:
      InflateRect(&bright, -rest, 0);
      bright.top = bright.bottom - kBrightWidth;
      break;
    case kBelow:
      InflateRect(&bright, -rest, 0);
      bright.bottom = bright.top + kBrightWidth;
      break;
    case kLeft:
      bright.left = bright.right - kBrightWidth;
      break;
    case kRight:
      bright.right = bright.left + kBrightWidth;
      break;
    default: {
      LOGFONTW look = {};
      look.lfHeight = -(all.bottom * 11 / 20);
      look.lfWeight = FW_SEMIBOLD;
      look.lfQuality = CLEARTYPE_QUALITY;
      wcscpy_s(look.lfFaceName, L"Segoe UI");
      const HFONT font = CreateFontIndirectW(&look);
      const HGDIOBJ before = SelectObject(paper, font);
      SetBkMode(paper, TRANSPARENT);
      SetTextColor(paper, RGB(255, 255, 255));
      DrawTextW(paper, kWords, -1, &all, DT_CENTER | DT_VCENTER | DT_SINGLELINE | DT_END_ELLIPSIS);
      SelectObject(paper, before);
      DeleteObject(font);
      bright = {};
    }
  }
  fill(bright, kBright);
  EndPaint(window, &paint);
}

LRESULT CALLBACK Answer(HWND window, UINT message, WPARAM one, LPARAM other) {
  switch (message) {
    case WM_PAINT:
      Paint(window);
      return 0;
    case WM_ERASEBKGND:
      return 1;
    case WM_NCHITTEST:
      return HTTRANSPARENT;
    case WM_MOUSEACTIVATE:
      return MA_NOACTIVATE;
    default:
      return DefWindowProcW(window, message, one, other);
  }
}

// Where each window goes. Empty ones have no room.
std::array<RECT, kCount> PlacesOf(const RECT& part, const RECT& screen) {
  const RECT around = {part.left - kWidth, part.top - kWidth, part.right + kWidth,
                       part.bottom + kWidth};
  std::array<RECT, kCount> places = {};
  places[kAbove] = {around.left, around.top, around.right, part.top};
  places[kBelow] = {around.left, part.bottom, around.right, around.bottom};
  places[kLeft] = {around.left, part.top, part.left, part.bottom};
  places[kRight] = {part.right, part.top, around.right, part.bottom};
  // It grows with the screen, as most people enlarge what is on a large one.
  const int height = (std::max)(24L, (screen.bottom - screen.top) / 45);
  const RECT label = {around.left, around.top - height, around.left + height * 8, around.top};
  // Half a label would say nothing.
  if (label.top >= screen.top) places[kLabel] = label;
  for (RECT& place : places) {
    // Another screen may lie next to this one. IntersectRect makes an empty one if nothing is left.
    RECT left = {};
    IntersectRect(&left, &place, &screen);
    place = left;
  }
  return places;
}

}  // namespace

struct Line::Shared {
  struct Wanted {
    RECT part;
    RECT screen;
  };

  std::mutex mutex;
  std::optional<Wanted> wanted;
  bool has_ended = false;
  // 0 until the windows are there.
  DWORD thread = 0;

  void Tell() {
    if (thread != 0) PostThreadMessageW(thread, kLookAgain, 0, 0);
  }

  // Runs on a thread of its own, because windows need one that always answers.
  void Run() {
    const RealPixels real;
    WNDCLASSW about = {};
    about.lpfnWndProc = Answer;
    about.hInstance = GetModuleHandleW(nullptr);
    about.lpszClassName = kClass;
    RegisterClassW(&about);
    std::array<HWND, kCount> windows = {};
    for (int side = 0; side < kCount; side++) {
      const HWND window = CreateWindowExW(
          WS_EX_LAYERED | WS_EX_TRANSPARENT | WS_EX_TOPMOST | WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW,
          kClass, L"", WS_POPUP, 0, 0, 0, 0, nullptr, nullptr, about.hInstance, nullptr);
      if (!window) continue;
      SetWindowLongPtrW(window, GWLP_USERDATA, side);
      SetLayeredWindowAttributes(window, 0, 255, LWA_ALPHA);
      SetWindowDisplayAffinity(window, kLeftOutOfCaptures);
      windows[side] = window;
    }
    MSG message = {};
    // So that the thread has a queue before anyone writes to it.
    PeekMessageW(&message, nullptr, 0, 0, PM_NOREMOVE);
    {
      const std::lock_guard lock(mutex);
      thread = GetCurrentThreadId();
    }
    for (;;) {
      std::optional<Wanted> now;
      {
        const std::lock_guard lock(mutex);
        if (has_ended) break;
        now = wanted;
      }
      const auto places =
          now ? PlacesOf(now->part, now->screen) : std::array<RECT, kCount>{};
      for (int side = 0; side < kCount; side++) {
        if (!windows[side]) continue;
        const RECT& at = places[side];
        if (IsRectEmpty(&at)) {
          ShowWindow(windows[side], SW_HIDE);
          continue;
        }
        SetWindowPos(windows[side], HWND_TOPMOST, at.left, at.top, at.right - at.left,
                     at.bottom - at.top, SWP_NOACTIVATE | SWP_SHOWWINDOW);
        InvalidateRect(windows[side], nullptr, FALSE);
      }
      while (GetMessageW(&message, nullptr, 0, 0) > 0) {
        if (message.hwnd == nullptr && message.message == kLookAgain) break;
        DispatchMessageW(&message);
      }
    }
    for (const HWND window : windows) {
      if (window) DestroyWindow(window);
    }
  }
};

Line::Line() : shared_(std::make_shared<Shared>()) {
  std::thread([shared = shared_] { shared->Run(); }).detach();
}

Line::~Line() {
  const std::lock_guard lock(shared_->mutex);
  shared_->has_ended = true;
  shared_->Tell();
}

void Line::Show(const RECT& part, const RECT& screen) {
  const std::lock_guard lock(shared_->mutex);
  auto& wanted = shared_->wanted;
  if (wanted && EqualRect(&wanted->part, &part) && EqualRect(&wanted->screen, &screen)) return;
  wanted = {part, screen};
  shared_->Tell();
}

void Line::Hide() {
  const std::lock_guard lock(shared_->mutex);
  if (!shared_->wanted) return;
  shared_->wanted.reset();
  shared_->Tell();
}
