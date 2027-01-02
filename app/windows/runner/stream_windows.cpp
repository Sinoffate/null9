#include "stream_windows.h"

#include <flutter/standard_method_codec.h>
#include <flutter_windows.h>

#include <utility>
#include <variant>

#include "win32_window.h"

// Flutter's library has these two, but its header does not show them yet, so
// they can change with any version of Flutter. The builds use one fixed
// version. If a new one has no such functions, linking fails. If it has them,
// compare them with flutter_windows_internal.h in Flutter's engine.
extern "C" {
struct FlutterDesktopViewControllerProperties {
  int width;
  int height;
};
__declspec(dllimport) FlutterDesktopViewControllerRef
FlutterDesktopEngineCreateViewController(
    FlutterDesktopEngineRef engine,
    const FlutterDesktopViewControllerProperties* properties);
__declspec(dllimport) FlutterDesktopEngineRef
FlutterDesktopEngineForId(int64_t engine_id);
}

namespace {

// How often, and how many times, a window over everything asks for the
// keyboard before it gives up.
constexpr UINT_PTR kFrontTimer = 0x4E39;
constexpr UINT kFrontWait = 100;
constexpr int kFrontTries = 15;

// Puts |window| in front, with the keyboard. Windows lets a program do that
// only if it is in front or got the last press. Null9 only looks at which keys
// are down, so a press in a game is the game's. While the two threads share
// their input, the press counts for this one too.
bool TakeFront(HWND window) {
  SetForegroundWindow(window);
  const HWND front = GetForegroundWindow();
  if (front == window) return true;
  // Sharing with a program that hangs would hang this one.
  if (!front || IsHungAppWindow(front)) return false;
  const DWORD own = GetCurrentThreadId();
  const DWORD other = GetWindowThreadProcessId(front, nullptr);
  if (other == 0 || other == own || !AttachThreadInput(own, other, TRUE)) {
    return false;
  }
  SetForegroundWindow(window);
  AttachThreadInput(own, other, FALSE);
  return GetForegroundWindow() == window;
}

}  // namespace

// A window with one stream in it.
class StreamWindow : public Win32Window {
 public:
  StreamWindow(StreamWindows* all, FlutterDesktopEngineRef engine)
      : all_(all), engine_(engine) {}

  ~StreamWindow() override {
    // Not left to the base class, which can't reach OnDestroy here any more.
    Destroy();
  }

  int64_t view() const { return view_; }

  // Places the window over the middle of |main_window|, on the same screen.
  void PlaceOver(HWND main_window) {
    RECT main;
    if (IsIconic(main_window) || !GetWindowRect(main_window, &main)) return;
    RECT own;
    GetWindowRect(GetHandle(), &own);
    const double scale =
        static_cast<double>(FlutterDesktopGetDpiForHWND(main_window)) /
        FlutterDesktopGetDpiForHWND(GetHandle());
    const LONG width = static_cast<LONG>((own.right - own.left) * scale);
    const LONG height = static_cast<LONG>((own.bottom - own.top) * scale);
    SetWindowPos(GetHandle(), nullptr, (main.left + main.right - width) / 2,
                 (main.top + main.bottom - height) / 2, width, height,
                 SWP_NOZORDER | SWP_NOACTIVATE);
  }

  // Lies over everything on all screens, whatever their scaling, until it closes.
  void CoverAll() {
    is_over_all_ = true;
    const HWND window = GetHandle();
    SetWindowLongPtr(window, GWL_STYLE, WS_POPUP);
    SetWindowLongPtr(window, GWL_EXSTYLE, WS_EX_TOPMOST | WS_EX_TOOLWINDOW);
    SetWindowPos(window, HWND_TOPMOST, GetSystemMetrics(SM_XVIRTUALSCREEN),
                 GetSystemMetrics(SM_YVIRTUALSCREEN),
                 GetSystemMetrics(SM_CXVIRTUALSCREEN),
                 GetSystemMetrics(SM_CYVIRTUALSCREEN),
                 SWP_NOACTIVATE | SWP_FRAMECHANGED);
  }

  // The person pressed a key for it, maybe in another program.
  void ToFront() {
    const HWND window = GetHandle();
    if (!TakeFront(window) && is_over_all_) {
      SetTimer(window, kFrontTimer, kFrontWait, nullptr);
    }
  }

  void SetFullScreen(bool full_screen) {
    if (full_screen == is_full_screen_) return;
    is_full_screen_ = full_screen;
    const HWND window = GetHandle();
    const LONG_PTR style = GetWindowLongPtr(window, GWL_STYLE);
    if (full_screen) {
      GetWindowPlacement(window, &before_);
      MONITORINFO monitor = {sizeof(monitor)};
      GetMonitorInfo(MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST),
                     &monitor);
      const RECT& all = monitor.rcMonitor;
      SetWindowLongPtr(window, GWL_STYLE, style & ~WS_OVERLAPPEDWINDOW);
      SetWindowPos(window, HWND_TOP, all.left, all.top, all.right - all.left,
                   all.bottom - all.top, SWP_NOOWNERZORDER | SWP_FRAMECHANGED);
    } else {
      SetWindowLongPtr(window, GWL_STYLE, style | WS_OVERLAPPEDWINDOW);
      SetWindowPlacement(window, &before_);
      SetWindowPos(window, nullptr, 0, 0, 0, 0,
                   SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOOWNERZORDER |
                       SWP_FRAMECHANGED);
    }
  }

 protected:
  bool OnCreate() override {
    const RECT area = GetClientArea();
    const FlutterDesktopViewControllerProperties size = {
        area.right - area.left, area.bottom - area.top};
    controller_ = FlutterDesktopEngineCreateViewController(engine_, &size);
    if (!controller_) return false;
    view_ = FlutterDesktopViewControllerGetViewId(controller_);
    SetChildContent(FlutterDesktopViewGetHWND(
        FlutterDesktopViewControllerGetView(controller_)));
    return true;
  }

  void OnDestroy() override {
    if (!controller_) return;
    // Flutter hears nothing of the window after this. Otherwise it would count it as
    // seen from then on, and never take the app for hidden again.
    LRESULT result = 0;
    FlutterDesktopViewControllerHandleTopLevelWindowProc(
        controller_, GetHandle(), WM_SHOWWINDOW, FALSE, 0, &result);
    FlutterDesktopViewControllerDestroy(std::exchange(controller_, nullptr));
  }

  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override {
    // The app stops drawing in the view first, and then closes the window.
    if (message == WM_CLOSE) {
      all_->OnClosing(view_);
      return 0;
    }
    if (message == WM_TIMER && wparam == kFrontTimer) {
      const bool is_in_front = TakeFront(window);
      if (is_in_front || ++front_tries_ >= kFrontTries) {
        KillTimer(window, kFrontTimer);
        if (!is_in_front) all_->OnNoInput(view_);
      }
      return 0;
    }
    // Windows would shrink or grow it for the screen that most of it is on.
    if (message == WM_DPICHANGED && is_over_all_) return 0;
    // A window also loses the keyboard while it is being destroyed. The app has
    // let go of it by then.
    if (message == WM_ACTIVATE && controller_) {
      all_->OnFocus(view_, LOWORD(wparam) != WA_INACTIVE);
    }
    LRESULT result = 0;
    if (controller_ &&
        FlutterDesktopViewControllerHandleTopLevelWindowProc(
            controller_, window, message, wparam, lparam, &result)) {
      return result;
    }
    return Win32Window::MessageHandler(window, message, wparam, lparam);
  }

 private:
  StreamWindows* all_;
  FlutterDesktopEngineRef engine_;
  FlutterDesktopViewControllerRef controller_ = nullptr;
  int64_t view_ = -1;
  bool is_full_screen_ = false;
  bool is_over_all_ = false;
  int front_tries_ = 0;
  WINDOWPLACEMENT before_ = {sizeof(before_)};
};

namespace {

std::wstring Wide(const std::string& text) {
  const int from = static_cast<int>(text.size());
  const int size =
      MultiByteToWideChar(CP_UTF8, 0, text.data(), from, nullptr, 0);
  std::wstring wide(size, L'\0');
  MultiByteToWideChar(CP_UTF8, 0, text.data(), from, wide.data(), size);
  return wide;
}

}  // namespace

StreamWindows::StreamWindows(flutter::FlutterEngine* engine, HWND main_window)
    : main_window_(main_window),
      channel_(
          std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
              engine->messenger(), "null9/stream_windows",
              &flutter::StandardMethodCodec::GetInstance())) {
  channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    const auto& about = std::get<flutter::EncodableMap>(*call.arguments());
    const auto get = [&about](const char* name) -> const auto& {
      return about.at(flutter::EncodableValue(name));
    };
    if (call.method_name() == "open") {
      const int64_t view =
          Open(get("engine").LongValue(), std::get<std::string>(get("title")),
               std::get<bool>(get("isFullScreen")),
               std::get<bool>(get("isOverAll")),
               std::get<bool>(get("isOutOfCaptures")));
      if (view < 0) {
        result->Error("open", "Windows did not open the window");
      } else {
        result->Success(flutter::EncodableValue(view));
      }
      return;
    }
    const auto found = open_.find(get("view").LongValue());
    if (found != open_.end()) {
      if (call.method_name() == "close") {
        open_.erase(found);
      } else if (call.method_name() == "setFullScreen") {
        found->second->SetFullScreen(std::get<bool>(get("isFullScreen")));
      }
    }
    result->Success();
  });
}

StreamWindows::~StreamWindows() {
  channel_->SetMethodCallHandler(nullptr);
  // Before the channel, which a window can use until it is gone.
  open_.clear();
}

int64_t StreamWindows::Open(int64_t engine_id, const std::string& title,
                            bool full_screen, bool over_all,
                            bool out_of_captures) {
  auto window = std::make_unique<StreamWindow>(
      this, FlutterDesktopEngineForId(engine_id));
  if (!window->Create(Wide(title), Win32Window::Point(10, 10),
                      Win32Window::Size(960, 540))) {
    return -1;
  }
  const int64_t view = window->view();
  if (over_all) {
    window->CoverAll();
  } else {
    window->PlaceOver(main_window_);
  }
  if (full_screen) window->SetFullScreen(true);
  if (out_of_captures) {
    // Before version 2004, Windows can't, and it is seen like any other.
    SetWindowDisplayAffinity(window->GetHandle(), WDA_EXCLUDEFROMCAPTURE);
  }
  auto& shown = open_[view] = std::move(window);
  shown->Show();
  shown->ToFront();
  return view;
}

void StreamWindows::OnClosing(int64_t view) {
  Tell("closing",
       {{flutter::EncodableValue("view"), flutter::EncodableValue(view)}});
}

void StreamWindows::OnFocus(int64_t view, bool has_focus) {
  Tell("focus",
       {{flutter::EncodableValue("view"), flutter::EncodableValue(view)},
        {flutter::EncodableValue("hasFocus"),
         flutter::EncodableValue(has_focus)}});
}

void StreamWindows::OnNoInput(int64_t view) {
  Tell("noInput",
       {{flutter::EncodableValue("view"), flutter::EncodableValue(view)}});
}

void StreamWindows::Tell(const char* method, flutter::EncodableMap about) {
  channel_->InvokeMethod(
      method, std::make_unique<flutter::EncodableValue>(std::move(about)));
}
