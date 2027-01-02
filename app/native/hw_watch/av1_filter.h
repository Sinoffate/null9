// Decides what of an AV1 stream may reach the graphics card's decoder. It does for AV1 what
// h265_filter.h does for H.265.
//
// The card takes no header of AV1. So this reads each of them to its last bit, and gives the
// values that the card asks for, and the compressed tiles.
//
// Numbers in brackets are sections of the AV1 specification.
#pragma once

#include <array>
#include <cstddef>
#include <cstdint>
#include <optional>
#include <vector>

#include "shape.h"

namespace hw_watch {

namespace av1 {

// How many earlier pictures a decoder keeps, and how many of them a frame names.
constexpr int kPlaces = 8;
constexpr int kReferences = 7;
constexpr int kSegments = 8;
// What a segment can change: its quality, and four strengths of the filter between blocks.
constexpr int kSegmentValues = 5;
// A card that encodes one picture with several parts of itself makes a few.
constexpr int kMostTiles = 16;

// The header of a video (5.5).
struct Sequence {
  uint32_t width = 0;
  uint32_t height = 0;
  bool has_large_blocks = false;
  bool has_filter_intra = false;
  bool has_intra_edge_filter = false;
  bool has_interintra = false;
  bool has_masks = false;
  bool has_warped_motion = false;
  bool has_dual_filter = false;
  // How many bits say the place of a picture in the stream, or 0.
  uint32_t order_bits = 0;
  bool has_distance_weights = false;
  bool has_earlier_motion = false;
  // 2 means that each frame says it.
  uint32_t screen_tools = 0;
  uint32_t whole_steps = 0;
  // Whether frames say that they are larger than what they hold. None may be.
  bool may_enlarge = false;
  bool has_cdef = false;
  bool has_restoration = false;
  bool has_separate_colors = false;

  bool operator==(const Sequence& other) const;
};

// Parts of the picture with values of their own (5.9.14).
struct Segments {
  bool is_on = false;
  bool has_new_map = false;
  bool has_map_from_earlier = false;
  bool has_new_values = false;
  std::array<std::array<bool, kSegmentValues>, kSegments> is_set = {};
  std::array<std::array<int16_t, kSegmentValues>, kSegments> value = {};
};

// How much the filter between blocks differs by where a block comes from (5.9.11).
struct FilterChanges {
  std::array<int8_t, 8> by_reference = {1, 0, 0, 0, -1, 0, -1, -1};
  std::array<int8_t, 2> by_mode = {0, 0};
};

// The header of a frame (5.9).
struct Picture {
  bool is_key = false;
  bool has_fixed_chances = false;
  bool keeps_old_chances = false;
  bool has_screen_tools = false;
  bool has_whole_steps = false;
  uint32_t order = 0;
  // Which of the references gives the values that this frame begins with. 7 means none.
  uint32_t first_reference = 7;
  // Where the decoder keeps the picture afterwards, one bit for each place.
  uint32_t kept_in = 0;
  // The place of each reference.
  std::array<uint8_t, kReferences> references = {};
  bool has_fine_steps = false;
  uint32_t interpolation = 0;
  bool can_switch_motion = false;
  bool uses_earlier_motion = false;

  // In blocks of 64 or 128 pixels.
  std::vector<uint16_t> tile_widths;
  std::vector<uint16_t> tile_heights;
  uint32_t tile_for_chances = 0;

  uint32_t quality = 0;
  int32_t quality_y_dc = 0;
  int32_t quality_u_dc = 0;
  int32_t quality_u_ac = 0;
  int32_t quality_v_dc = 0;
  int32_t quality_v_ac = 0;
  Segments segments;
  bool changes_quality = false;
  uint32_t quality_step = 0;
  bool changes_filter = false;
  uint32_t filter_step = 0;
  bool changes_each_filter = false;

  // Between blocks: two for the brightness, and one for each color.
  std::array<uint8_t, 4> filter = {};
  uint32_t filter_sharpness = 0;
  bool has_filter_changes = false;
  bool has_new_filter_changes = false;
  FilterChanges filter_changes;

  uint32_t cdef_damping = 0;
  uint32_t cdef_bits = 0;
  struct Strength {
    uint8_t primary = 0;
    uint8_t secondary = 0;
  };
  std::array<Strength, 8> cdef_y = {};
  std::array<Strength, 8> cdef_uv = {};

  // As in the header: none, any, Wiener or self-guided.
  std::array<uint8_t, 3> restoration = {};
  // As powers of two. 8 is the largest, and stands there if there is none.
  uint32_t restoration_size_y = 8;
  uint32_t restoration_size_uv = 8;

  bool can_choose_transforms = false;
  bool has_two_references = false;
  bool has_skip_mode = false;
  bool has_warped_motion = false;
  bool has_few_transforms = false;
};

struct SafeFrame {
  Shape shape;
  Sequence sequence;
  Picture picture;
  // Row by row. They point into the frame that Pass was given.
  struct Tile {
    const uint8_t* data = nullptr;
    size_t size = 0;
  };
  std::vector<Tile> tiles;
};

class Reader;

// For the frames of one stream, in the order in which they are decoded.
class Filter {
 public:
  // `safe` is only filled for kGive.
  Verdict Pass(const uint8_t* data, size_t size, SafeFrame* safe);

 private:
  // What later frames can take over from a picture that the decoder keeps.
  struct Kept {
    uint32_t order = 0;
    Segments segments;
    FilterChanges filter_changes;
  };

  Picture ReadPicture(const Sequence& sequence, Reader* reader, uint32_t* length_bytes) const;
  bool HasSkipMode(const Sequence& sequence, const Picture& picture) const;

  bool is_unfit_ = false;
  bool has_begun_ = false;
  std::optional<Sequence> sequence_;
  // All of them are there after a key frame, which fills every place.
  std::array<Kept, kPlaces> kept_;
};

}  // namespace av1

}  // namespace hw_watch
