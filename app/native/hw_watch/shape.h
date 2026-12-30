// What the filters and decoders of both formats have in common.
#pragma once

#include <cstdint>
#include <functional>

namespace hw_watch {

// What encoders of shares make at most, and what every decoder that we use can do.
constexpr int kLargestWidth = 4096;
constexpr int kLargestHeight = 2304;

// The picture inside what the decoder makes, which can be a little larger.
struct Shape {
  int coded_width = 0;
  int coded_height = 0;
  int left = 0;
  int top = 0;
  int width = 0;
  int height = 0;

  bool operator==(const Shape& other) const {
    return coded_width == other.coded_width && coded_height == other.coded_height &&
           left == other.left && top == other.top && width == other.width &&
           height == other.height;
  }
  bool operator!=(const Shape& other) const { return !(*this == other); }
};

// All of the picture that the decoder made, as NV12. Shape says which part of it to show.
struct Planes {
  const uint8_t* y;
  const uint8_t* uv;
  int stride;
};

using TakePlanes = std::function<void(const Planes& planes)>;

enum class Verdict {
  kGive,
  // The stream has not begun yet for us.
  kNeedsKeyFrame,
  // Not for the graphics card, and neither is the rest of this stream.
  kUnfit,
};

}  // namespace hw_watch
