#ifndef RUNNER_EDGE_WINDOW_H_
#define RUNNER_EDGE_WINDOW_H_

#include <windows.h>

#include <optional>

#include "window_memory.h"

struct EdgePlace {
  bool is_left = false;
  // In pixels of a monitor without scaling.
  int width = 0;
  int bar_width = 0;
  // How much beside the bar belongs to the window. 0 is all of it.
  int panel_height = 0;
  // Without this, a press on the bar leaves the keyboard with the game.
  bool takes_keys = true;
};

// Makes the app's window a bar without a frame at the edge of its monitor, above other
// windows, and back.
class EdgeWindow {
 public:
  explicit EdgeWindow(WindowMemory& memory) : memory_(memory) {}

  void Set(HWND window, const EdgePlace& place);
  void End(HWND window);

  bool is_on() const { return is_on_; }

  // Must see every message of the window. Answers those that need no other answer.
  std::optional<LRESULT> OnMessage(HWND window, UINT message, WPARAM wparam);

 private:
  void Place(HWND window);
  void Shape(HWND window, int width, int height, int dpi);

  WindowMemory& memory_;
  bool is_on_ = false;
  EdgePlace place_;
  LONG_PTR style_ = 0;
  // Of the monitor it stands on.
  POINT middle_ = {};
};

#endif  // RUNNER_EDGE_WINDOW_H_
