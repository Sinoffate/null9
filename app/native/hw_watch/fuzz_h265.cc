// Tries the H.265 filter with random streams. README.md says how to run it.
#include <algorithm>
#include <cstdlib>

#include "h265_filter.h"
#include "frames.h"

using hw_watch::Shape;
using hw_watch::Verdict;
using hw_watch::h265::Filter;
using hw_watch::h265::SafeFrame;

namespace {

void Need(bool is_right) {
  if (!is_right) std::abort();
}

// What the graphics card relies on.
void Check(const SafeFrame& frame) {
  const Shape& shape = frame.shape;
  Need(shape.coded_width <= hw_watch::kLargestWidth &&
       shape.coded_height <= hw_watch::kLargestHeight);
  Need(shape.width >= 16 && shape.height >= 16 && shape.left >= 0 && shape.top >= 0);
  Need(shape.left + shape.width <= shape.coded_width &&
       shape.top + shape.height <= shape.coded_height);
  Need(frame.sequence.pictures >= 1 && frame.sequence.pictures <= 16);
  Need(frame.references.size() < frame.sequence.pictures);
  Need(!frame.is_key || (frame.references.empty() && frame.order == 0));
  uint32_t back = 0;
  for (const auto& reference : frame.references) {
    Need(reference.back > back && static_cast<int32_t>(reference.back) <= frame.order);
    back = reference.back;
  }
  Need(!frame.slices.empty());
  for (const auto& slice : frame.slices) {
    Need(slice.begin >= 4 && slice.size > 2 && slice.begin + slice.size <= frame.data.size());
    Need(frame.data[slice.begin - 1] == 1);
  }
}

}  // namespace

extern "C" int LLVMFuzzerTestOneInput(const uint8_t* data, size_t size) {
  Filter filter;
  Filter again;
  for (const auto& [frame, frame_size] : FramesOf(data, size)) {
    SafeFrame safe;
    if (filter.Pass(frame, frame_size, &safe) != Verdict::kGive) continue;
    Check(safe);
    // What it lets through has to pass once more, and stay as it is.
    SafeFrame same;
    Need(again.Pass(safe.data.data(), safe.data.size(), &same) == Verdict::kGive);
    Need(same.data == safe.data && same.order == safe.order);
  }
  return 0;
}
