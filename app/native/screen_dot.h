#ifndef NULL9_SCREEN_DOT_H_
#define NULL9_SCREEN_DOT_H_

#include <algorithm>
#include <cmath>
#include <cstdint>

// Where the dot of someone who points lies on the real screen, in its pixels. The
// numbers for its look are those of lib/pointing/dot_painter.dart.
namespace screen_dot {

struct Area {
  int32_t left;
  int32_t top;
  int32_t width;
  int32_t height;
};

struct Spot {
  int32_t x;
  int32_t y;
};

// From the middle of the dot to the nearest corner of the name.
constexpr double kNameRight = 14, kNameBelow = 18;

// How long the dot stays after it moved, and how much of that it fades.
constexpr uint64_t kStaysMs = 3000, kFadesMs = 500;
// How long the ring is larger after a click.
constexpr uint64_t kPressedMs = 600;

// Whether a part of the width or height can be true. Another app said it.
inline bool IsSane(double part) { return part >= 0 && part <= 1; }

// The pixel of |area| at these parts of its width and height.
inline Spot Find(const Area& area, double x, double y) {
  const auto at = [](int32_t from, int32_t size, double part) {
    return from + static_cast<int32_t>(
                      std::lround(part * std::max(0, size - 1)));
  };
  return {at(area.left, area.width, x), at(area.top, area.height, y)};
}

// Where the name begins, as seen from the middle of the dot. It is below and to the right
// unless |area| ends there.
inline Spot FindName(const Area& area, const Spot& dot, int32_t width,
                     int32_t height, double scale) {
  const auto right = static_cast<int32_t>(std::lround(kNameRight * scale));
  const auto below = static_cast<int32_t>(std::lround(kNameBelow * scale));
  const bool has_right = dot.x + right + width <= area.left + area.width;
  const bool has_below = dot.y + below + height <= area.top + area.height;
  return {has_right ? right : -right - width,
          has_below ? below : -below - height};
}

// How much of the dot can be seen so long after it moved, from 0 to 255.
inline uint8_t Opacity(uint64_t age_ms, bool fades) {
  if (age_ms >= kStaysMs) return 0;
  if (!fades || age_ms <= kStaysMs - kFadesMs) return 255;
  return static_cast<uint8_t>((kStaysMs - age_ms) * 255 / kFadesMs);
}

}  // namespace screen_dot

#endif  // NULL9_SCREEN_DOT_H_
