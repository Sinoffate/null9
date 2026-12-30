// Tests window_place.h. Build and run it with:
// c++ -std=c++14 -Wall -Werror app/native/test/window_place_test.cpp -o /tmp/t && /tmp/t
#include "../window_place.h"

#include <cstdio>

using window_place::Fit;
using window_place::IsSane;
using window_place::MoveBetween;
using window_place::Rect;

static int failures = 0;

static void Expect(const char* what, const Rect& got, const Rect& wanted) {
  if (got == wanted) return;
  failures++;
  std::printf("%s: got %d,%d %dx%d, wanted %d,%d %dx%d\n", what, got.left,
              got.top, got.width, got.height, wanted.left, wanted.top,
              wanted.width, wanted.height);
}

static void Expect(const char* what, bool is_right) {
  if (is_right) return;
  failures++;
  std::printf("%s: wrong\n", what);
}

int main() {
  const Rect middle = {0, 0, 1920, 1040};
  const Rect left = {-2560, -200, 2560, 1400};
  const std::vector<Rect> both = {middle, left};

  const Rect on_left = {-2000, 100, 1280, 720};
  Expect("stays on a monitor left of the main one", Fit(on_left, both),
         on_left);
  const Rect across = {-600, 50, 1280, 720};
  Expect("stays across two monitors", Fit(across, both), across);
  const Rect wide = {-2500, 0, 4000, 900};
  Expect("stays wider than one monitor", Fit(wide, both), wide);
  const Rect half = {-7, 0, 974, 1047};
  Expect("stays snapped to a half, with its invisible edge",
         Fit(half, {middle}), half);
  const Rect partly = {1700, 500, 1280, 720};
  Expect("stays partly outside", Fit(partly, {middle}), partly);

  Expect("comes back from a missing monitor", Fit(on_left, {middle}),
         {0, 100, 1280, 720});
  Expect("goes to the nearest monitor",
         Fit({5000, 100, 1280, 720}, {left, middle}), {640, 100, 1280, 720});
  Expect("does not hide its title bar above", Fit({100, -400, 1280, 720}, {middle}),
         {100, 0, 1280, 720});
  Expect("does not hide its title bar below", Fit({100, 1035, 1280, 720}, {middle}),
         {100, 320, 1280, 720});
  Expect("shrinks to a smaller monitor", Fit({0, 0, 2500, 1300}, {middle}),
         middle);
  Expect("stays without any monitor", Fit(on_left, {}), on_left);

  Expect("moves to the same place on another monitor",
         MoveBetween({100, 50, 800, 600}, middle, left),
         {-2460, -150, 800, 600});

  Expect("stands at the right edge", AtEdge(left, 96, false),
         {left.left + left.width - 96, left.top, 96, left.height});
  Expect("stands at the left edge", AtEdge(middle, 96, true),
         {middle.left, middle.top, 96, middle.height});
  Expect("is never wider than the monitor", AtEdge(middle, 9999, false), middle);
  Expect("always has a width", AtEdge(middle, -5, true),
         {middle.left, middle.top, 1, middle.height});

  Expect("takes a true place", IsSane(on_left));
  Expect("refuses no size", !IsSane({0, 0, 0, 0}));
  Expect("refuses a huge place", !IsSane({INT32_MAX, 0, 1280, 720}));
  Expect("refuses a huge size", !IsSane({0, 0, 1280, INT32_MAX}));

  if (failures == 0) std::puts("The window goes where it should.");
  return failures == 0 ? 0 : 1;
}
