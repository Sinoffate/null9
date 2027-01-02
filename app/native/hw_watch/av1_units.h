// Cuts an AV1 stream into its frames, for the tests of the filter.
#pragma once

#include <cstddef>
#include <cstdint>
#include <utility>
#include <vector>

#include "../av1_frames/av1_frames.h"

// Before each frame stands a unit that says so. Shares leave it out, and so does this.
inline std::vector<std::pair<const uint8_t*, size_t>> Av1FramesOf(const uint8_t* data,
                                                                  size_t size) {
  constexpr int kDelimiter = 2;
  std::vector<std::pair<const uint8_t*, size_t>> frames;
  size_t begin = 0;
  const auto end_at = [&](size_t end) {
    if (end > begin) frames.emplace_back(data + begin, end - begin);
  };
  for (size_t at = 0; at < size;) {
    const size_t start = at;
    const int kind = data[at++] >> 3 & 15;
    const auto length = null9::av1::ReadLength({data, size}, &at);
    if (!length || *length > size - at) break;
    at += *length;
    if (kind != kDelimiter) continue;
    end_at(start);
    begin = at;
  }
  end_at(size);
  return frames;
}
