// Writes the headers of H.264, which VA-API leaves to the program that uses it. The names are
// those of the standard, ITU-T H.264.
#pragma once

#include <cstddef>
#include <cstdint>
#include <vector>

namespace hw_share {

struct H264Settings {
  int width;
  int height;
  int frame_rate;
  int kbps;
  // Whether a decoder has to know the High profile. Otherwise it is Constrained Baseline.
  bool is_high;
};

// What our streams always have.
constexpr int kLog2MaxFrameNum = 8;
constexpr int kInitialQp = 26;

struct Header {
  // With the start code, and with the bytes that keep start codes out of the rest.
  std::vector<uint8_t> data;
  size_t bits;
};

// The level that the size, the frame rate and the bitrate need, such as 42 for 4.2.
int LevelOf(const H264Settings& settings);

// The two parameter sets, one after the other.
Header ParameterSets(const H264Settings& settings, int level);

// The header of the only slice of a frame. The slice data has to follow it bit by bit.
Header SliceHeader(const H264Settings& settings, bool is_key, uint32_t frame_num,
                   uint32_t idr_pic_id);

}  // namespace hw_share
