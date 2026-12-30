// Says what is in encoded frames, for the tests on Windows and Linux.
#pragma once

#include <cstddef>
#include <cstdint>
#include <cstdio>
#include <set>
#include <vector>

#include "format.h"

namespace hw_share {

// Prints the kinds of parts in key frames and in the others, and the parameter sets of the first
// frame. A viewer's filter has to know what real encoders write.
template <typename Frame>
void PrintParts(const std::vector<Frame>& frames, Format format) {
  const bool is_h265 = format == Format::kH265;
  const auto is_set = [&](int kind) {
    return is_h265 ? kind >= 32 && kind <= 34 : kind == 7 || kind == 8;
  };
  std::set<int> kinds[2];
  std::vector<uint8_t> sets;
  for (const Frame& frame : frames) {
    const std::vector<uint8_t>& data = frame.data;
    bool is_in_set = false;
    for (size_t at = 0; at < data.size(); ++at) {
      const bool is_start =
          at + 3 < data.size() && data[at] == 0 && data[at + 1] == 0 && data[at + 2] == 1;
      if (is_start) {
        const int kind = is_h265 ? data[at + 3] >> 1 & 63 : data[at + 3] & 31;
        kinds[frame.is_key ? 0 : 1].insert(kind);
        is_in_set = &frame == &frames.front() && is_set(kind);
      }
      if (is_in_set) sets.push_back(data[at]);
    }
  }
  std::printf("  parts of key frames:");
  for (const int kind : kinds[0]) std::printf(" %d", kind);
  std::printf(", of others:");
  for (const int kind : kinds[1]) std::printf(" %d", kind);
  std::printf("\n  parameter sets: ");
  for (const uint8_t byte : sets) std::printf("%02x", byte);
  std::printf("\n");
}

}  // namespace hw_share
