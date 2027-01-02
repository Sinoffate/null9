// Tests screen_dot.h. Build and run it with:
// c++ -std=c++14 -Wall -Werror app/native/test/screen_dot_test.cpp -o /tmp/t && /tmp/t
#include "../screen_dot.h"

#include <cstdio>

using namespace screen_dot;

static int failures = 0;

static void Expect(const char* what, const Spot& got, const Spot& wanted) {
  if (got.x == wanted.x && got.y == wanted.y) return;
  failures++;
  std::printf("%s: got %d,%d, wanted %d,%d\n", what, got.x, got.y, wanted.x,
              wanted.y);
}

static void Expect(const char* what, bool is_right) {
  if (is_right) return;
  failures++;
  std::printf("%s: wrong\n", what);
}

int main() {
  const Area main_screen = {0, 0, 1920, 1080};
  // A larger one with enlarged text, to the left of it and a bit higher.
  const Area left_screen = {-3840, -200, 3840, 2160};

  Expect("the first pixel", Find(main_screen, 0, 0), {0, 0});
  Expect("the last pixel", Find(main_screen, 1, 1), {1919, 1079});
  Expect("the middle", Find(main_screen, 0.5, 0.5), {960, 540});
  Expect("on the other screen", Find(left_screen, 0, 0), {-3840, -200});
  Expect("still on the other screen", Find(left_screen, 1, 1), {-1, 1959});
  Expect("a quarter of the other screen", Find(left_screen, 0.25, 0.75),
         {-2880, 1419});
  Expect("in a window", Find({100, 50, 801, 601}, 0.5, 0.5), {500, 350});
  Expect("nothing to point at", Find({5, 6, 0, 0}, 1, 1), {5, 6});

  Expect("the name is below", FindName(main_screen, {960, 540}, 60, 24, 1),
         {14, 18});
  Expect("the name grows with the text",
         FindName(left_screen, {-2000, 500}, 120, 48, 2), {28, 36});
  Expect("the name goes to the left",
         FindName(main_screen, {1900, 540}, 60, 24, 1), {-74, 18});
  Expect("the name goes up", FindName(main_screen, {960, 1070}, 60, 24, 1),
         {14, -42});
  Expect("the name stays on its own screen",
         FindName(left_screen, {-10, 1950}, 120, 48, 2), {-148, -84});

  Expect("a place outside is refused", !IsSane(-0.01) && !IsSane(1.01));
  Expect("no number is refused", !IsSane(std::nan("")));
  Expect("the edges are fine", IsSane(0) && IsSane(1));

  Expect("seen at first", Opacity(0, true) == 255);
  Expect("seen until it fades", Opacity(2500, true) == 255);
  Expect("half gone", Opacity(2750, true) == 127);
  Expect("gone", Opacity(3000, true) == 0 && Opacity(3000, false) == 0);
  Expect("goes at once without motion", Opacity(2999, false) == 255);

  if (failures == 0) std::printf("All right\n");
  return failures == 0 ? 0 : 1;
}
