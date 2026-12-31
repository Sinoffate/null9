#ifndef RUNNER_TRAY_H_
#define RUNNER_TRAY_H_

#include <windows.h>

#include <shellapi.h>

#include <functional>
#include <optional>
#include <utility>

// Hides the app's window in the tray, beside the clock, when it is minimized or
// closed, if the person wants that. The other half is lib/ui/tray.dart.
//
// Without an icon to bring it back, the window is never hidden.
class Tray {
 public:
  // |window_class| is that of the app's window. Brings back the window of a
  // copy of the app that is hidden, and returns whether there was one.
  static bool OpenOther(const wchar_t* window_class);

  void Start(HWND window) { window_ = window; }
  void Stop();

  void Set(bool minimizes, bool closes);

  // Says in the icon's menu that others see the person, with an entry that
  // calls |on_stop|. Null while the camera is off.
  void SetCamera(std::function<void()> on_stop) {
    on_stop_camera_ = std::move(on_stop);
  }

  // Brings the window to the front, also out of the tray.
  void Open();

  // Must see every message of the window before Flutter does. Flutter must not
  // see those with an answer.
  std::optional<LRESULT> OnMessage(UINT message, WPARAM wparam, LPARAM lparam);

 private:
  NOTIFYICONDATA Data() const;
  bool AddIcon();
  void RemoveIcon();
  // False without an icon.
  bool Hide();
  void ShowMenu(int x, int y);

  HWND window_ = nullptr;
  bool minimizes_ = false;
  bool closes_ = false;
  bool has_icon_ = false;
  std::function<void()> on_stop_camera_;
  // Nothing may keep the window from closing.
  bool is_ending_ = false;
};

#endif  // RUNNER_TRAY_H_
