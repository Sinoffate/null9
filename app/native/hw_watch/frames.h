// Cuts an H.265 stream into its frames, for the tests of the filter.
#pragma once

#include <cstddef>
#include <cstdint>
#include <utility>
#include <vector>

// A frame begins with the first part after a slice that is no further slice of the same picture.
inline std::vector<std::pair<const uint8_t*, size_t>> FramesOf(const uint8_t* data, size_t size) {
  std::vector<std::pair<const uint8_t*, size_t>> frames;
  size_t begin = 0;
  bool has_slice = false;
  for (size_t at = 0; at + 5 < size; ++at) {
    if (data[at] != 0 || data[at + 1] != 0 || data[at + 2] != 1) continue;
    const int type = data[at + 3] >> 1 & 63;
    const bool is_slice = type < 32;
    const bool begins_picture = is_slice ? (data[at + 5] & 0x80) != 0 : type != 40;
    if (has_slice && begins_picture) {
      const size_t end = at > begin && data[at - 1] == 0 ? at - 1 : at;
      frames.emplace_back(data + begin, end - begin);
      begin = end;
      has_slice = false;
    }
    has_slice = has_slice || is_slice;
  }
  if (size > begin) frames.emplace_back(data + begin, size - begin);
  return frames;
}
