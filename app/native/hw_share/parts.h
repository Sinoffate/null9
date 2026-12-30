// Says what is in encoded frames, for the tests on Windows and Linux.
#pragma once

#include <cstddef>
#include <cstdint>
#include <cstdio>
#include <set>
#include <vector>

#include "format.h"

namespace hw_share {

// One part of an AV1 frame (an "OBU"), as in 5.3 of the AV1 specification.
struct Av1Part {
  int kind;
  size_t start;
  size_t end;
};

constexpr int kAv1SequenceHeader = 1;

// The parts of an AV1 frame. Fewer than there are if one doesn't say how long it is, or is cut off.
inline std::vector<Av1Part> Av1Parts(const std::vector<uint8_t>& data) {
  std::vector<Av1Part> parts;
  size_t at = 0;
  while (at < data.size()) {
    const size_t start = at;
    const uint8_t header = data[at];
    const bool has_extension = header & 4;
    const bool has_length = header & 2;
    at += has_extension ? 2 : 1;
    if (!has_length) break;
    uint64_t length = 0;
    bool is_whole = false;
    for (int i = 0; i < 8 && at < data.size() && !is_whole; ++i) {
      const uint8_t byte = data[at++];
      length |= static_cast<uint64_t>(byte & 127) << (7 * i);
      is_whole = !(byte & 128);
    }
    if (!is_whole || length > data.size() - at) break;
    at += static_cast<size_t>(length);
    parts.push_back({header >> 3 & 15, start, at});
  }
  return parts;
}

// Whether a viewer can start with each key frame, because it has the header of the video.
template <typename Frame>
bool HaveAv1Headers(const std::vector<Frame>& frames) {
  for (const Frame& frame : frames) {
    if (!frame.is_key) continue;
    bool has_header = false;
    for (const Av1Part& part : Av1Parts(frame.data)) has_header |= part.kind == kAv1SequenceHeader;
    if (!has_header) return false;
  }
  return true;
}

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
    if (format == Format::kAv1) {
      for (const Av1Part& part : Av1Parts(data)) {
        kinds[frame.is_key ? 0 : 1].insert(part.kind);
        if (&frame == &frames.front() && part.kind == kAv1SequenceHeader) {
          sets.insert(sets.end(), data.begin() + static_cast<std::ptrdiff_t>(part.start),
                      data.begin() + static_cast<std::ptrdiff_t>(part.end));
        }
      }
      continue;
    }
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
