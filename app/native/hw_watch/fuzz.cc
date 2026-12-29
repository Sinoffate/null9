// Tries the filter with random streams. README.md says how to run it.
#include <cstdlib>

#include "h264_filter.h"

using hw_watch::Filter;
using hw_watch::SafeFrame;
using hw_watch::Shape;
using hw_watch::Verdict;

namespace {

bool IsSane(const Shape& shape) {
  return shape.coded_width <= hw_watch::kLargestWidth &&
         shape.coded_height <= hw_watch::kLargestHeight && shape.width >= 16 &&
         shape.height >= 16 && shape.left >= 0 && shape.top >= 0 &&
         shape.left + shape.width <= shape.coded_width &&
         shape.top + shape.height <= shape.coded_height;
}

// Where the first frame that is not a key frame begins, or the middle.
size_t SecondFrame(const uint8_t* data, size_t size) {
  for (size_t i = 0; i + 4 < size; ++i) {
    if (data[i] == 0 && data[i + 1] == 0 && data[i + 2] == 0 && data[i + 3] == 1 &&
        data[i + 4] == 0x41) {
      return i;
    }
  }
  return size / 2;
}

}  // namespace

extern "C" int LLVMFuzzerTestOneInput(const uint8_t* data, size_t size) {
  const size_t second = SecondFrame(data, size);
  Filter filter;
  Filter again;
  const auto check = [&](const uint8_t* frame, size_t frame_size) {
    SafeFrame safe;
    if (filter.Pass(frame, frame_size, &safe) != Verdict::kGive) return;
    // What it lets through has to pass once more, and stay as it is.
    SafeFrame same;
    if (again.Pass(safe.data.data(), safe.data.size(), &same) != Verdict::kGive ||
        same.data != safe.data || !IsSane(safe.shape)) {
      std::abort();
    }
  };
  check(data, second);
  check(data + second, size - second);
  return 0;
}
