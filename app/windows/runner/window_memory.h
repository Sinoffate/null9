#ifndef RUNNER_WINDOW_MEMORY_H_
#define RUNNER_WINDOW_MEMORY_H_

#include <windows.h>

#include "../../native/window_place.h"

// Remembers where the app's window was, how large, and whether it was maximized. It is
// kept in the registry, for this person on this computer, so an update does not touch it.
class WindowMemory {
 public:
  // Puts |window|, which is still hidden, where it was the last time.
  void Restore(HWND window);

  // How to show the window for the first time, for ShowWindow.
  int show_command() const {
    return start_.is_maximized ? SW_SHOWMAXIMIZED : SW_SHOWNORMAL;
  }

  // Must see every message of the window.
  void OnMessage(HWND window, UINT message, WPARAM wparam);

  // Keeps the place that |window| has now, while it stands somewhere else for a time.
  void Pause(HWND window);

  // Puts |window| back there, and remembers its places again.
  void Resume(HWND window);

 private:
  // What the registry holds. After a change, give kValue in the .cpp file a new name.
  struct Place {
    // In pixels of the whole desktop. Of a maximized window, where it goes when
    // it is not maximized any more.
    window_place::Rect rect;
    int32_t dpi;
    int32_t is_maximized;
  };

  static Place Read(HWND window);
  static void Move(HWND window, const window_place::Rect& rect);
  void Save(HWND window);

  // Where the window was put at the start.
  Place start_ = {};
  // Where the window goes after a pause.
  Place before_ = {};
  bool is_ready_ = false;
  bool has_changed_ = false;
};

#endif  // RUNNER_WINDOW_MEMORY_H_
