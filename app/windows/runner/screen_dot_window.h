#ifndef RUNNER_SCREEN_DOT_WINDOW_H_
#define RUNNER_SCREEN_DOT_WINDOW_H_

#include <windows.h>

#include <cstdint>
#include <optional>
#include <string>

#include "../../native/screen_dot.h"

// Shows where a viewer points, on the real screen. The mouse goes through it, it
// never takes the keyboard, and it is not in the picture that anyone captures.
// It opens and changes nothing of another program.
class ScreenDotWindow {
 public:
  struct Target {
    // The number of a screen as WebRTC counts them, or the handle of a window.
    int64_t id;
    bool is_window;
  };

  ScreenDotWindow() = default;
  ~ScreenDotWindow();

  ScreenDotWindow(const ScreenDotWindow&) = delete;
  ScreenDotWindow& operator=(const ScreenDotWindow&) = delete;

  // Puts the dot at these parts of the width and height of |target|. False if
  // nobody can see it there now, such as on a minimized window, and always where
  // it would be in the picture too.
  bool Show(const Target& target, double x, double y, bool is_pressed,
            const std::wstring& name);
  void Hide();

  // For its test.
  HWND window() const { return window_; }

 private:
  static LRESULT CALLBACK OnMessage(HWND window, UINT message, WPARAM wparam,
                                    LPARAM lparam);

  bool Create();
  // Draws again what has changed since, and hides it when its time is over.
  // False if it isn't on the screen after that.
  bool Update();
  bool Draw(const screen_dot::Area& area, uint8_t opacity, bool is_pressed);

  HWND window_ = nullptr;
  // It won't work later either.
  bool cannot_hide_ = false;
  ULONG_PTR gdiplus_ = 0;
  Target target_ = {};
  double x_ = 0, y_ = 0;
  std::wstring name_;
  ULONGLONG moved_at_ = 0;
  std::optional<ULONGLONG> pressed_at_;
};

#endif  // RUNNER_SCREEN_DOT_WINDOW_H_
