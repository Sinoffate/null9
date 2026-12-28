// Decides what of a stream may reach the graphics card's decoder.
//
// The video comes from someone else, and drivers are not made to take video from people who
// want to break them. So nothing goes on as it came. This reads every part of a frame that a
// decoder acts on, lets only plain video through, and writes the parameter sets anew from the
// values it checked. The processor decodes everything else.
//
// It does not look at the compressed picture itself, which a driver still has to read.
#pragma once

#include <cstddef>
#include <cstdint>
#include <map>
#include <optional>
#include <vector>

namespace hw_watch {

// What encoders of shares make at most, and what every decoder that we use can do.
constexpr int kLargestWidth = 4096;
constexpr int kLargestHeight = 2304;

// The picture inside what the decoder makes, which is always a multiple of 16.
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

struct SafeFrame {
  // Each part begins with 0, 0, 0, 1. A key frame begins with the parameter sets.
  std::vector<uint8_t> data;
  bool is_key = false;
  Shape shape;
};

enum class Verdict {
  kGive,
  // The stream has not begun yet for us.
  kNeedsKeyFrame,
  // Not for the graphics card, and neither is the rest of this stream.
  kUnfit,
};

namespace h264 {

// The parts of a sequence parameter set that matter (H.264, 7.3.2.1.1).
struct Sequence {
  uint32_t profile = 0;
  uint32_t constraints = 0;
  uint32_t level = 0;
  uint32_t frame_number_bits = 0;
  uint32_t order_type = 0;
  uint32_t order_bits = 0;
  uint32_t references = 0;
  bool may_skip_numbers = false;
  uint32_t columns = 0;
  uint32_t rows = 0;
  bool is_direct_8x8 = false;
  // Left, right, top and bottom, in steps of two pixels.
  uint32_t cut[4] = {};
};

// The same for a picture parameter set (7.3.2.2).
struct Picture {
  uint32_t id = 0;
  bool is_cabac = false;
  bool has_order_in_frame = false;
  uint32_t references[2] = {};
  bool is_weighted = false;
  uint32_t weighted_both_ways = 0;
  int32_t start_quality = 0;
  int32_t start_quality_switching = 0;
  int32_t color_offset = 0;
  bool has_deblocking = false;
  bool is_intra_apart = false;
  bool has_more = false;
  bool is_8x8 = false;
  int32_t second_color_offset = 0;
};

}  // namespace h264

// For the frames of one stream, in the order in which they are decoded.
class Filter {
 public:
  // `safe` is only filled for kGive.
  Verdict Pass(const uint8_t* data, size_t size, SafeFrame* safe);

 private:
  bool is_unfit_ = false;
  bool has_begun_ = false;
  std::optional<h264::Sequence> sequence_;
  std::map<uint32_t, h264::Picture> pictures_;
};

}  // namespace hw_watch
