// Decides what of an H.265 stream may reach the graphics card's decoder. It does for H.265
// what h264_filter.h does for H.264, and is stricter, as only our own encoders make H.265.
//
// The decoder of H.265 is the graphics card's own, without Windows' in between. So besides the
// frame, this gives the values that the card asks for.
#pragma once

#include <cstddef>
#include <cstdint>
#include <optional>
#include <vector>

#include "shape.h"

namespace hw_watch {

namespace h265 {

// How many pictures a decoder keeps at most, with the one that it decodes.
constexpr uint32_t kMostPictures = 16;

// The parts of a sequence parameter set that matter (H.265, 7.3.2.2.1).
struct Sequence {
  bool is_high_tier = false;
  uint32_t level = 0;
  uint32_t width = 0;
  uint32_t height = 0;
  // Left, right, top and bottom, in steps of two pixels.
  uint32_t cut[4] = {};
  uint32_t order_bits = 0;
  // With the one that is decoded.
  uint32_t pictures = 0;
  // Sizes of blocks, as powers of two: 3 is 8 pixels.
  uint32_t smallest_block = 0;
  uint32_t largest_block = 0;
  uint32_t smallest_transform = 0;
  uint32_t largest_transform = 0;
  uint32_t depth_predicted = 0;
  uint32_t depth_intra = 0;
  bool has_uneven_parts = false;
  bool has_sample_offsets = false;
  bool has_earlier_motion = false;
  bool has_strong_smoothing = false;

  // An earlier picture that a frame needs, or that the decoder has to keep for later ones.
  struct Reference {
    // How many steps before the picture that is decoded.
    uint32_t back = 0;
    bool is_used = false;
  };
  using References = std::vector<Reference>;
  // Those that slices can name by their number.
  std::vector<References> known_references;
};

// The same for a picture parameter set (7.3.2.3.1).
struct Picture {
  // Whether slices could need the slice before them. We let none through that does.
  bool may_join_slices = false;
  bool hides_signs = false;
  bool has_start_choice = false;
  uint32_t references[2] = {};
  int32_t start_quality = 0;
  bool is_intra_apart = false;
  bool skips_transforms = false;
  bool changes_quality = false;
  uint32_t quality_depth = 0;
  int32_t color_offset[2] = {};
  bool has_color_offsets_in_slices = false;
  bool filters_across_slices = false;
  bool has_deblocking = false;
  bool can_change_deblocking = false;
  bool is_deblocking_off = false;
  int32_t deblocking[2] = {};
  uint32_t merge_level = 0;
};

struct SafeFrame {
  // Each part begins with 0, 0, 0, 1. A key frame begins with the parameter sets.
  std::vector<uint8_t> data;
  bool is_key = false;
  Shape shape;

  // Where the slices are in `data`, each without the 0, 0, 0, 1 before it.
  struct Slice {
    size_t begin;
    size_t size;
  };
  std::vector<Slice> slices;
  Sequence sequence;
  Picture picture;
  // The place of the picture in the stream. Every picture has a higher one than the one before
  // it, except for a key frame, which has 0.
  int32_t order = 0;
  // Everything the decoder has to keep. It was given all of them since the last key frame.
  Sequence::References references;
  // How many bits the slices take to say that, or 0 if they name one of the sequence's.
  uint32_t reference_bits = 0;
};

// For the frames of one stream, in the order in which they are decoded.
class Filter {
 public:
  // `safe` is only filled for kGive.
  Verdict Pass(const uint8_t* data, size_t size, SafeFrame* safe);

 private:
  bool is_unfit_ = false;
  bool has_begun_ = false;
  std::optional<Sequence> sequence_;
  std::optional<Picture> picture_;
  int32_t last_order_ = 0;
  // The order from which the next frame counts on, as it only gives the last bits of its own.
  int32_t counted_order_ = 0;
  // The pictures that the decoder has.
  std::vector<int32_t> kept_;
};

}  // namespace h265

}  // namespace hw_watch
