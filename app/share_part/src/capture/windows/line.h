// The line on the screen around the part of it that viewers see.
#pragma once

#include <windows.h>

#include <memory>

// It lies outside the part, so it can't be in what goes out. Windows also leaves it out of every
// capture, as far as it knows how to. It takes no clicks and no focus. Without it, the share goes
// on all the same.
class Line {
 public:
  Line();
  ~Line();
  Line(const Line&) = delete;
  Line& operator=(const Line&) = delete;

  // Puts it around `part` of a screen that lies at `screen`, both in real pixels of the desktop.
  // Where the part reaches to the edge of the screen, there is no room for it.
  void Show(const RECT& part, const RECT& screen);
  void Hide();

 private:
  struct Shared;
  std::shared_ptr<Shared> shared_;
};
