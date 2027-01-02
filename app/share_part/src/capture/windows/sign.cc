#include "sign.h"

#include <windows.h>

#include <algorithm>
#include <memory>
#include <mutex>
#include <string>
#include <thread>

namespace {

// As in line.cc.
constexpr DWORD kLeftOutOfCaptures = 0x11;

constexpr COLORREF kEdge = RGB(255, 208, 64);
constexpr COLORREF kGround = RGB(8, 28, 32);
constexpr COLORREF kFirst = RGB(255, 255, 255);
constexpr COLORREF kSecond = RGB(176, 194, 194);

constexpr wchar_t kClass[] = L"Null9Sign";

struct Words {
  std::wstring first;
  std::wstring second;
  RECT screen;

  // How many pixels this is, for a length on a screen with 900 lines. Most people enlarge what is on
  // a larger one.
  int Real(int length) const {
    return MulDiv(length, (std::max)(900L, screen.bottom - screen.top), 900);
  }

  RECT Place() const {
    const int width = (std::min)(Real(500), static_cast<int>(screen.right - screen.left));
    const int left = (screen.left + screen.right - width) / 2;
    const int top = screen.top + Real(20);
    return {left, top, left + width, top + Real(64)};
  }
};

void Write(HDC paper, const std::wstring& text, RECT place, int height, int weight,
           COLORREF color) {
  LOGFONTW look = {};
  look.lfHeight = -height;
  look.lfWeight = weight;
  look.lfQuality = CLEARTYPE_QUALITY;
  wcscpy_s(look.lfFaceName, L"Segoe UI");
  const HFONT font = CreateFontIndirectW(&look);
  const HGDIOBJ before = SelectObject(paper, font);
  SetTextColor(paper, color);
  // A name can have a "&" in it.
  DrawTextW(paper, text.c_str(), -1, &place,
            DT_VCENTER | DT_SINGLELINE | DT_END_ELLIPSIS | DT_NOPREFIX);
  SelectObject(paper, before);
  DeleteObject(font);
}

void Paint(HWND window, const Words& words) {
  PAINTSTRUCT paint = {};
  const HDC paper = BeginPaint(window, &paint);
  RECT all = {};
  GetClientRect(window, &all);
  const HPEN pen = CreatePen(PS_INSIDEFRAME, words.Real(2), kEdge);
  const HBRUSH ground = CreateSolidBrush(kGround);
  const HGDIOBJ pen_before = SelectObject(paper, pen);
  const HGDIOBJ ground_before = SelectObject(paper, ground);
  const int round = words.Real(20);
  RoundRect(paper, all.left, all.top, all.right, all.bottom, round, round);
  SelectObject(paper, ground_before);
  SetBkMode(paper, TRANSPARENT);

  // A screen with a line through it.
  SelectObject(paper, GetStockObject(NULL_BRUSH));
  const int left = words.Real(18);
  const int top = words.Real(23);
  const int right = left + words.Real(20);
  const int bottom = top + words.Real(14);
  Rectangle(paper, left, top, right, bottom);
  MoveToEx(paper, left, bottom, nullptr);
  LineTo(paper, right, top);
  MoveToEx(paper, left + words.Real(5), bottom + words.Real(4), nullptr);
  LineTo(paper, right - words.Real(5), bottom + words.Real(4));
  SelectObject(paper, ground_before);
  SelectObject(paper, pen_before);
  DeleteObject(ground);
  DeleteObject(pen);

  const LONG from = words.Real(52);
  const LONG to = all.right - words.Real(12);
  const LONG middle = words.Real(33);
  Write(paper, words.first, {from, words.Real(10), to, middle}, words.Real(16), FW_SEMIBOLD,
        kFirst);
  Write(paper, words.second, {from, middle, to, words.Real(54)}, words.Real(14), FW_NORMAL,
        kSecond);
  EndPaint(window, &paint);
}

LRESULT CALLBACK Answer(HWND window, UINT message, WPARAM one, LPARAM other) {
  switch (message) {
    case WM_PAINT:
      if (const auto* words =
              reinterpret_cast<const Words*>(GetWindowLongPtrW(window, GWLP_USERDATA))) {
        Paint(window, *words);
        return 0;
      }
      break;
    case WM_ERASEBKGND:
      return 1;
    case WM_NCHITTEST:
      return HTTRANSPARENT;
    case WM_MOUSEACTIVATE:
      return MA_NOACTIVATE;
    default:
      break;
  }
  return DefWindowProcW(window, message, one, other);
}

struct Shared {
  std::mutex mutex;
  bool has_ended = false;
  // 0 until the window is there, and after it.
  DWORD thread = 0;

  // Runs on a thread of its own, because a window needs one that always answers.
  void Run(const Words& words) {
    SetThreadDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
    WNDCLASSW about = {};
    about.lpfnWndProc = Answer;
    about.hInstance = GetModuleHandleW(nullptr);
    about.lpszClassName = kClass;
    RegisterClassW(&about);
    const RECT at = words.Place();
    const int width = at.right - at.left;
    const int height = at.bottom - at.top;
    const HWND window = CreateWindowExW(
        WS_EX_LAYERED | WS_EX_TRANSPARENT | WS_EX_TOPMOST | WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW,
        kClass, L"", WS_POPUP, at.left, at.top, width, height, nullptr, nullptr, about.hInstance,
        nullptr);
    if (!window) return;
    MSG message = {};
    // So that the thread has a queue before anyone writes to it.
    PeekMessageW(&message, nullptr, 0, 0, PM_NOREMOVE);
    bool may_show = SetWindowDisplayAffinity(window, kLeftOutOfCaptures) != 0;
    {
      const std::lock_guard lock(mutex);
      thread = GetCurrentThreadId();
      may_show = may_show && !has_ended;
    }
    if (may_show) {
      SetWindowLongPtrW(window, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(&words));
      SetLayeredWindowAttributes(window, 0, 255, LWA_ALPHA);
      const int round = words.Real(20);
      // Windows frees it together with the window.
      SetWindowRgn(window, CreateRoundRectRgn(0, 0, width + 1, height + 1, round, round), FALSE);
      SetWindowPos(window, HWND_TOPMOST, 0, 0, 0, 0,
                   SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_SHOWWINDOW);
      while (GetMessageW(&message, nullptr, 0, 0) > 0) DispatchMessageW(&message);
    }
    {
      // Windows can give the number to another thread after this one.
      const std::lock_guard lock(mutex);
      thread = 0;
    }
    DestroyWindow(window);
  }
};

}  // namespace

struct Null9Sign {
  std::shared_ptr<Shared> shared;
};

Null9Sign* null9_sign_show(const wchar_t* first, const wchar_t* second, const int32_t* edges) {
  try {
    auto shared = std::make_shared<Shared>();
    auto sign = std::make_unique<Null9Sign>(Null9Sign{shared});
    const Words words = {first, second, {edges[0], edges[1], edges[2], edges[3]}};
    std::thread([shared, words] { shared->Run(words); }).detach();
    return sign.release();
  } catch (...) {
    return nullptr;
  }
}

void null9_sign_hide(Null9Sign* sign) {
  {
    const std::lock_guard lock(sign->shared->mutex);
    sign->shared->has_ended = true;
    if (sign->shared->thread != 0) PostThreadMessageW(sign->shared->thread, WM_QUIT, 0, 0);
  }
  delete sign;
}
