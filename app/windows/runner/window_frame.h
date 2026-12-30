#ifndef RUNNER_WINDOW_FRAME_H_
#define RUNNER_WINDOW_FRAME_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <memory>
#include <optional>

// Lets the app draw the title bar of its window itself. To Windows it stays a title bar, so
// moving and snapping work as in any window. The other half is lib/ui/window_frame.dart.
class WindowFrame {
 public:
  ~WindowFrame() { Stop(); }

  // |view| is the child that Flutter draws in, and fills |window|. Nothing changes until
  // the app asks for it.
  void Start(HWND window, HWND view, flutter::BinaryMessenger* messenger);
  void Stop();

  // Must see every message of the window, before Flutter does. Answers those that need no
  // other answer.
  std::optional<LRESULT> OnMessage(UINT message, WPARAM wparam, LPARAM lparam);

 private:
  using Value = flutter::EncodableValue;

  // What the mouse does with the button to maximize, as the app knows it.
  enum class Button { kIdle = 0, kHovered = 1, kPressed = 2 };

  static LRESULT CALLBACK ViewProc(HWND view, UINT message, WPARAM wparam,
                                   LPARAM lparam, UINT_PTR id, DWORD_PTR data);

  void Answer(const flutter::MethodCall<Value>& call,
              std::unique_ptr<flutter::MethodResult<Value>> result);
  // Whether the app draws the title bar now. The edge bar has none.
  bool IsDrawn() const;
  // |area| comes with the sides and the bottom already set. |window| is the whole window as
  // it will be, which may not be where it is now.
  void SetClientArea(RECT& area, const RECT& window) const;
  // Opens the menu of the window at this place of the screen.
  void ShowMenu(LPARAM place) const;
  // What is at this place of the screen, as in WM_NCHITTEST. HTCLIENT if it is Flutter's.
  LRESULT PartAt(LPARAM place) const;
  void SetButton(Button button);
  void TellState();

  HWND window_ = nullptr;
  HWND view_ = nullptr;
  std::unique_ptr<flutter::MethodChannel<Value>> channel_;
  bool is_on_ = false;
  // In pixels of a monitor without scaling.
  int height_ = 0;
  int button_width_ = 0;
  Button button_ = Button::kIdle;
  bool is_maximized_ = false;
  bool is_active_ = false;
};

#endif  // RUNNER_WINDOW_FRAME_H_
