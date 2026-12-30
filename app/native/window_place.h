#ifndef NULL9_WINDOW_PLACE_H_
#define NULL9_WINDOW_PLACE_H_

#include <algorithm>
#include <cstdint>
#include <vector>

// Where the app's window goes when the app starts again. The runners of Windows and Linux
// share this. They read and write the place themselves.
namespace window_place {

struct Rect {
  int32_t left;
  int32_t top;
  int32_t width;
  int32_t height;
};

inline bool operator==(const Rect& a, const Rect& b) {
  return a.left == b.left && a.top == b.top && a.width == b.width &&
         a.height == b.height;
}

// Whether a saved place can be true. The file or registry may hold anything.
inline bool IsSane(const Rect& window) {
  constexpr int32_t kFar = 100000;
  return window.left > -kFar && window.left < kFar && window.top > -kFar &&
         window.top < kFar && window.width >= 100 && window.width < kFar &&
         window.height >= 100 && window.height < kFar;
}

// How much of |a| is on |b|.
inline int64_t Overlap(const Rect& a, const Rect& b) {
  const int64_t width = std::min(a.left + a.width, b.left + b.width) -
                        std::max(a.left, b.left);
  const int64_t height = std::min(a.top + a.height, b.top + b.height) -
                         std::max(a.top, b.top);
  return width > 0 && height > 0 ? width * height : 0;
}

// How far |a| is from |b|, or 0 if they touch.
inline int64_t Distance(const Rect& a, const Rect& b) {
  const int64_t x = std::max(
      {0, b.left - (a.left + a.width), a.left - (b.left + b.width)});
  const int64_t y =
      std::max({0, b.top - (a.top + a.height), a.top - (b.top + b.height)});
  return x + y;
}

// Moves |window| from one screen to the same place on another.
inline Rect MoveBetween(Rect window, const Rect& from, const Rect& to) {
  window.left += to.left - from.left;
  window.top += to.top - from.top;
  return window;
}

// Leaves |window| where it was if a person can still take hold of its title bar there.
// Otherwise, such as when its monitor is gone, moves it onto the nearest of |screens|, which
// are the parts of the monitors that windows may use.
inline Rect Fit(Rect window, const std::vector<Rect>& screens) {
  if (screens.empty()) return window;

  // A line along the middle of its title bar.
  const Rect title = {window.left, window.top + 16, window.width, 1};
  int64_t visible = 0;
  int32_t left = screens[0].left, top = screens[0].top;
  int32_t right = left, bottom = top;
  const Rect* best = &screens[0];
  for (const Rect& screen : screens) {
    visible += Overlap(title, screen);
    left = std::min(left, screen.left);
    top = std::min(top, screen.top);
    right = std::max(right, screen.left + screen.width);
    bottom = std::max(bottom, screen.top + screen.height);
    const int64_t more = Overlap(window, screen) - Overlap(window, *best);
    if (more > 0 || (more == 0 && Distance(window, screen) <
                                      Distance(window, *best))) {
      best = &screen;
    }
  }
  // Windows counts an invisible edge around a window as part of it.
  constexpr int32_t kEdge = 32;
  if (visible >= 120 && window.width <= right - left + kEdge &&
      window.height <= bottom - top + kEdge) {
    return window;
  }

  window.width = std::min(window.width, best->width);
  window.height = std::min(window.height, best->height);
  window.left = std::max(
      best->left,
      std::min(window.left, best->left + best->width - window.width));
  window.top = std::max(
      best->top,
      std::min(window.top, best->top + best->height - window.height));
  return window;
}

// A bar along the left or right edge of |screen|, from its top to its bottom.
inline Rect AtEdge(const Rect& screen, int32_t width, bool is_left) {
  width = std::max(1, std::min(width, screen.width));
  return {is_left ? screen.left : screen.left + screen.width - width,
          screen.top, width, screen.height};
}

}  // namespace window_place

#endif  // NULL9_WINDOW_PLACE_H_
