#include "av1_filter.h"

#include <algorithm>
#include <tuple>
#include <utility>

#include "../av1_frames/av1_frames.h"
#include "bits.h"

namespace hw_watch::av1 {

// Reads bits, the highest of each byte first. AV1 has no extra bytes between them.
class Reader {
 public:
  Reader(const uint8_t* data, size_t size) : data_(data), size_(size) {}

  uint32_t Take(int count) {
    uint32_t value = 0;
    for (; count > 0; --count) {
      Need(at_ / 8 < size_);
      value = value << 1 | (data_[at_ / 8] >> (7 - at_ % 8) & 1);
      ++at_;
    }
    return value;
  }

  bool Flag() { return Take(1) != 0; }

  // A number with a sign, "su(n)".
  int32_t Signed(int count) {
    const auto value = static_cast<int32_t>(Take(count));
    const int32_t half = 1 << (count - 1);
    return value & half ? value - 2 * half : value;
  }

  // A number below `count`, where the lower ones can take a bit less, "ns(n)".
  uint32_t Below(uint32_t count) {
    int bits = 0;
    while (count >> bits) ++bits;
    const uint32_t short_ones = (1u << bits) - count;
    const uint32_t value = Take(bits - 1);
    if (value < short_ones) return value;
    return (value << 1) - short_ones + Take(1);
  }

  // Zeros to the next byte.
  void Align() {
    while (at_ % 8 != 0) Need(!Flag());
  }

  // The end of a unit: a 1, and then only zeros (5.3.4).
  void End() {
    Need(Flag());
    Align();
    for (; at_ / 8 < size_; at_ += 8) Need(data_[at_ / 8] == 0);
  }

  // What follows, from a whole byte on.
  Unit Rest() const { return {data_ + at_ / 8, size_ - at_ / 8}; }

 private:
  const uint8_t* const data_;
  const size_t size_;
  size_t at_ = 0;
};

namespace {

using null9::Bytes;

// Thrown when an earlier frame got lost on the way. It never leaves the filter either.
struct Lost {};

// More than any real header of a video has.
constexpr size_t kLongestHeader = 64;
// A decoder needs at least this much room for a tile (A.3).
constexpr uint32_t kWidestTile = 4096;
constexpr uint32_t kLargestTile = 4096 * 2304;
constexpr uint32_t kMostColumns = 64;
constexpr uint32_t kMostRows = 64;
constexpr uint32_t kNoReference = 7;
constexpr uint32_t kSaidByFrames = 2;
constexpr uint32_t kAnyInterpolation = 4;
constexpr int kQuality = 0;
constexpr int32_t kLargestValue[kSegmentValues] = {255, 63, 63, 63, 63};
constexpr int kValueBits[kSegmentValues] = {8, 6, 6, 6, 6};

Sequence ReadSequence(const Unit& unit) {
  Need(unit.size <= kLongestHeader);
  Reader bits(unit.data, unit.size);
  Sequence set;
  Need(bits.Take(3) == 0);           // The Main profile.
  Need(!bits.Flag() && !bits.Flag());  // No single picture.
  Need(!bits.Flag());                // No times for a decoder's buffer.
  const bool has_delay = bits.Flag();
  // One way to decode it, with its only layer.
  Need(bits.Take(5) == 0 && bits.Take(12) == 0);
  // The level is only a promise. What counts is the size.
  if (bits.Take(5) > 7) bits.Flag();
  if (has_delay && bits.Flag()) bits.Take(4);

  const int width_bits = static_cast<int>(bits.Take(4)) + 1;
  const int height_bits = static_cast<int>(bits.Take(4)) + 1;
  set.width = bits.Take(width_bits) + 1;
  set.height = bits.Take(height_bits) + 1;
  Need(set.width >= 16 && set.width <= static_cast<uint32_t>(kLargestWidth));
  Need(set.height >= 16 && set.height <= static_cast<uint32_t>(kLargestHeight));
  Need(!bits.Flag());  // No numbers for frames.

  set.has_large_blocks = bits.Flag();
  set.has_filter_intra = bits.Flag();
  set.has_intra_edge_filter = bits.Flag();
  set.has_interintra = bits.Flag();
  set.has_masks = bits.Flag();
  set.has_warped_motion = bits.Flag();
  set.has_dual_filter = bits.Flag();
  const bool has_order = bits.Flag();
  if (has_order) {
    set.has_distance_weights = bits.Flag();
    set.has_earlier_motion = bits.Flag();
  }
  set.screen_tools = bits.Flag() ? kSaidByFrames : bits.Take(1);
  set.whole_steps = kSaidByFrames;
  if (set.screen_tools > 0 && !bits.Flag()) set.whole_steps = bits.Take(1);
  if (has_order) set.order_bits = bits.Take(3) + 1;
  set.may_enlarge = bits.Flag();
  set.has_cdef = bits.Flag();
  set.has_restoration = bits.Flag();

  // The colors (5.5.2): 8 bits, and not only gray.
  Need(!bits.Flag() && !bits.Flag());
  if (bits.Flag()) {
    const uint32_t primaries = bits.Take(8);
    const uint32_t transfer = bits.Take(8);
    const uint32_t matrix = bits.Take(8);
    // These mean full colors, without saying so. And 0 alone is not for this profile.
    Need(primaries != 1 || transfer != 13 || matrix != 0);
    Need(matrix != 0);
  }
  bits.Flag();              // The range.
  Need(bits.Take(2) != 3);  // Where the colors are.
  set.has_separate_colors = bits.Flag();
  Need(!bits.Flag());  // No film grain.
  bits.End();
  return set;
}

// The smallest number of times to double `block` to reach `target`.
uint32_t Doublings(uint32_t block, uint32_t target) {
  uint32_t times = 0;
  while (block << times < target) ++times;
  return times;
}

// One more for each 1, up to `most`.
uint32_t CountUp(Reader* bits, uint32_t least, uint32_t most) {
  uint32_t value = least;
  while (value < most && bits->Flag()) ++value;
  return value;
}

// How many bytes say the length of a tile, or 0 if there is only one tile (5.9.15).
uint32_t ReadTiles(const Sequence& set, Reader* bits, Picture* picture) {
  const int shift = set.has_large_blocks ? 7 : 6;
  // The specification counts in blocks of 8 first. It comes to the same.
  const auto blocks = [shift](uint32_t pixels) { return (pixels + (1u << shift) - 1) >> shift; };
  const uint32_t columns = blocks(set.width);
  const uint32_t rows = blocks(set.height);
  const uint32_t widest = kWidestTile >> shift;
  uint32_t largest = kLargestTile >> (2 * shift);
  const uint32_t least_columns = Doublings(widest, columns);
  const uint32_t least_tiles = std::max(least_columns, Doublings(largest, rows * columns));

  const auto split_evenly = [](uint32_t whole, uint32_t doublings, std::vector<uint16_t>* parts) {
    const uint32_t part = (whole + (1u << doublings) - 1) >> doublings;
    for (uint32_t at = 0; at < whole; at += part) {
      parts->push_back(static_cast<uint16_t>(std::min(part, whole - at)));
    }
  };
  const auto split = [bits](uint32_t whole, uint32_t longest, uint32_t most,
                            std::vector<uint16_t>* parts) {
    for (uint32_t at = 0; at < whole;) {
      Need(parts->size() < most);
      const uint32_t part = bits->Below(std::min(whole - at, longest)) + 1;
      parts->push_back(static_cast<uint16_t>(part));
      at += part;
    }
  };
  uint32_t column_bits = 0;
  uint32_t row_bits = 0;
  if (bits->Flag()) {
    column_bits = CountUp(bits, least_columns, Doublings(1, std::min(columns, kMostColumns)));
    split_evenly(columns, column_bits, &picture->tile_widths);
    row_bits = CountUp(bits, least_tiles > column_bits ? least_tiles - column_bits : 0,
                       Doublings(1, std::min(rows, kMostRows)));
    split_evenly(rows, row_bits, &picture->tile_heights);
  } else {
    split(columns, widest, kMostColumns, &picture->tile_widths);
    largest = rows * columns;
    if (least_tiles > 0) largest >>= least_tiles + 1;
    const uint32_t width =
        *std::max_element(picture->tile_widths.begin(), picture->tile_widths.end());
    split(rows, std::max(largest / width, 1u), kMostRows, &picture->tile_heights);
    column_bits = Doublings(1, static_cast<uint32_t>(picture->tile_widths.size()));
    row_bits = Doublings(1, static_cast<uint32_t>(picture->tile_heights.size()));
  }
  const size_t count = picture->tile_widths.size() * picture->tile_heights.size();
  Need(count <= kMostTiles);
  if (column_bits + row_bits == 0) return 0;
  picture->tile_for_chances = bits->Take(static_cast<int>(column_bits + row_bits));
  Need(picture->tile_for_chances < count);
  return bits->Take(2) + 1;
}

// 5.9.12.
void ReadQuality(const Sequence& set, Reader* bits, Picture* picture) {
  const auto change = [bits] { return bits->Flag() ? bits->Signed(7) : 0; };
  picture->quality = bits->Take(8);
  picture->quality_y_dc = change();
  const bool has_two = set.has_separate_colors && bits->Flag();
  picture->quality_u_dc = change();
  picture->quality_u_ac = change();
  picture->quality_v_dc = has_two ? change() : picture->quality_u_dc;
  picture->quality_v_ac = has_two ? change() : picture->quality_u_ac;
  Need(!bits->Flag());  // No tables.
}

// 5.9.14. `earlier` has the values that it can take over.
Segments ReadSegments(bool has_earlier, const Segments& earlier, Reader* bits) {
  Segments segments;
  segments.is_on = bits->Flag();
  if (!segments.is_on) return segments;
  segments.has_new_map = true;
  segments.has_new_values = true;
  if (has_earlier) {
    segments.has_new_map = bits->Flag();
    if (segments.has_new_map) segments.has_map_from_earlier = bits->Flag();
    segments.has_new_values = bits->Flag();
  }
  if (!segments.has_new_values) {
    segments.is_set = earlier.is_set;
    segments.value = earlier.value;
    return segments;
  }
  for (size_t i = 0; i < segments.is_set.size(); ++i) {
    for (size_t j = 0; j < kSegmentValues; ++j) {
      if (!bits->Flag()) continue;
      segments.is_set[i][j] = true;
      segments.value[i][j] = static_cast<int16_t>(
          std::clamp(bits->Signed(kValueBits[j] + 1), -kLargestValue[j], kLargestValue[j]));
    }
    // No segment that always takes the same reference, has nothing of its own, or doesn't move.
    Need(bits->Take(3) == 0);
  }
  return segments;
}

// Whether no block loses anything, which no share needs (5.9.2).
bool IsLossless(const Picture& picture) {
  if (picture.quality_y_dc || picture.quality_u_dc || picture.quality_u_ac ||
      picture.quality_v_dc || picture.quality_v_ac) {
    return false;
  }
  const auto is_lossless = [&](size_t segment) {
    const auto& segments = picture.segments;
    const int32_t change =
        segments.is_set[segment][kQuality] ? segments.value[segment][kQuality] : 0;
    return static_cast<int32_t>(picture.quality) + change <= 0;
  };
  for (size_t i = 0; i < kSegments; ++i) {
    if (!is_lossless(i)) return false;
  }
  return true;
}

// 5.9.11. `changes` has the values that it begins with.
void ReadFilter(const FilterChanges& changes, Reader* bits, Picture* picture) {
  const auto take = [bits] { return static_cast<uint8_t>(bits->Take(6)); };
  picture->filter[0] = take();
  picture->filter[1] = take();
  if (picture->filter[0] || picture->filter[1]) {
    picture->filter[2] = take();
    picture->filter[3] = take();
  }
  picture->filter_sharpness = bits->Take(3);
  picture->has_filter_changes = bits->Flag();
  // As the specification has it, the values stay, also while they are not used.
  picture->filter_changes = changes;
  if (!picture->has_filter_changes) return;
  picture->has_new_filter_changes = bits->Flag();
  if (!picture->has_new_filter_changes) return;
  const auto change = [bits](int8_t* value) {
    if (bits->Flag()) *value = static_cast<int8_t>(bits->Signed(7));
  };
  for (int8_t& value : picture->filter_changes.by_reference) change(&value);
  for (int8_t& value : picture->filter_changes.by_mode) change(&value);
}

// 5.9.19.
void ReadCdef(Reader* bits, Picture* picture) {
  picture->cdef_damping = bits->Take(2);
  picture->cdef_bits = bits->Take(2);
  const auto strength = [bits] {
    Picture::Strength both;
    both.primary = static_cast<uint8_t>(bits->Take(4));
    both.secondary = static_cast<uint8_t>(bits->Take(2));
    return both;
  };
  for (size_t i = 0; i < size_t{1} << picture->cdef_bits; ++i) {
    picture->cdef_y[i] = strength();
    picture->cdef_uv[i] = strength();
  }
}

// 5.9.20.
void ReadRestoration(const Sequence& set, Reader* bits, Picture* picture) {
  for (uint8_t& kind : picture->restoration) kind = static_cast<uint8_t>(bits->Take(2));
  const bool has_colors = picture->restoration[1] || picture->restoration[2];
  if (!picture->restoration[0] && !has_colors) return;
  uint32_t size = bits->Take(1);
  if (set.has_large_blocks) {
    ++size;
  } else if (size) {
    size += bits->Take(1);
  }
  picture->restoration_size_y = 6 + size;
  picture->restoration_size_uv = picture->restoration_size_y;
  if (has_colors) picture->restoration_size_uv -= bits->Take(1);
}

// How far `a` is after `b`, where the numbers begin anew after the highest one (7.1.2).
int32_t Distance(const Sequence& set, uint32_t a, uint32_t b) {
  if (set.order_bits == 0) return 0;
  const auto difference = static_cast<int32_t>(a) - static_cast<int32_t>(b);
  const int32_t half = 1 << (set.order_bits - 1);
  return (difference & (half - 1)) - (difference & half);
}

// Cuts tiles out of the unit that `bits` has read up to them (5.11.1).
void ReadTileGroup(const Picture& picture, uint32_t length_bytes, Reader* bits,
                   std::vector<SafeFrame::Tile>* tiles) {
  const size_t count = picture.tile_widths.size() * picture.tile_heights.size();
  size_t last = count - 1;
  if (count > 1 && bits->Flag()) {
    const auto number_bits =
        static_cast<int>(Doublings(1, static_cast<uint32_t>(picture.tile_widths.size())) +
                         Doublings(1, static_cast<uint32_t>(picture.tile_heights.size())));
    Need(bits->Take(number_bits) == tiles->size());
    last = bits->Take(number_bits);
  }
  Need(last < count && last >= tiles->size());
  bits->Align();
  Unit rest = bits->Rest();
  while (tiles->size() <= last) {
    size_t size = rest.size;
    // The last one goes to the end.
    if (tiles->size() < last) {
      Need(rest.size >= length_bytes);
      size = 1;
      for (uint32_t i = 0; i < length_bytes; ++i) size += size_t{rest.data[i]} << (8 * i);
      rest = {rest.data + length_bytes, rest.size - length_bytes};
    }
    Need(size > 0 && size <= rest.size);
    tiles->push_back({rest.data, size});
    rest = {rest.data + size, rest.size - size};
  }
}

}  // namespace

bool Sequence::operator==(const Sequence& other) const {
  const auto all = [](const Sequence& set) {
    return std::tie(set.width, set.height, set.has_large_blocks, set.has_filter_intra,
                    set.has_intra_edge_filter, set.has_interintra, set.has_masks,
                    set.has_warped_motion, set.has_dual_filter, set.order_bits,
                    set.has_distance_weights, set.has_earlier_motion, set.screen_tools,
                    set.whole_steps, set.may_enlarge, set.has_cdef, set.has_restoration,
                    set.has_separate_colors);
  };
  return all(*this) == all(other);
}

// Whether a frame of this kind says if it has blocks that take all from two references (5.9.22).
bool Filter::HasSkipMode(const Sequence& set, const Picture& picture) const {
  if (!picture.has_two_references || set.order_bits == 0) return false;
  std::optional<uint32_t> before;
  std::optional<uint32_t> after;
  for (const uint8_t place : picture.references) {
    const uint32_t order = kept_[place].order;
    const int32_t distance = Distance(set, order, picture.order);
    if (distance < 0 && (!before || Distance(set, order, *before) > 0)) before = order;
    if (distance > 0 && (!after || Distance(set, order, *after) < 0)) after = order;
  }
  if (!before) return false;
  if (after) return true;
  return std::any_of(picture.references.begin(), picture.references.end(), [&](uint8_t place) {
    return Distance(set, kept_[place].order, *before) < 0;
  });
}

// The whole header of a frame (5.9.2).
Picture Filter::ReadPicture(const Sequence& set, Reader* reader, uint32_t* length_bytes) const {
  Reader& bits = *reader;
  Picture picture;
  Need(!bits.Flag());  // It does not show an earlier one again.
  const uint32_t kind = bits.Take(2);
  Need(kind <= 1);
  picture.is_key = kind == 0;
  Need(bits.Flag());  // It is shown at once.
  const bool stands_errors = picture.is_key || bits.Flag();
  picture.has_fixed_chances = bits.Flag();
  picture.has_screen_tools =
      set.screen_tools == kSaidByFrames ? bits.Flag() : set.screen_tools != 0;
  if (picture.has_screen_tools) {
    picture.has_whole_steps =
        set.whole_steps == kSaidByFrames ? bits.Flag() : set.whole_steps != 0;
  }
  Need(!bits.Flag());  // It has the size of the video.
  const auto order_bits = static_cast<int>(set.order_bits);
  picture.order = bits.Take(order_bits);
  if (!stands_errors) picture.first_reference = bits.Take(3);
  picture.kept_in = picture.is_key ? 0xFF : bits.Take(8);
  if (!picture.is_key && stands_errors) {
    // These should be there.
    for (const Kept& kept : kept_) {
      if (bits.Take(order_bits) != kept.order) throw Lost{};
    }
  }
  if (!picture.is_key) {
    Need(order_bits == 0 || !bits.Flag());  // No short form for the references.
    for (uint8_t& place : picture.references) place = static_cast<uint8_t>(bits.Take(3));
  }
  if (set.may_enlarge) Need(!bits.Flag());
  // A size that a player could show it in. Nothing of ours uses it.
  if (bits.Flag()) bits.Take(32);
  if (picture.is_key) {
    // No copies from within the picture.
    if (picture.has_screen_tools) Need(!bits.Flag());
  } else {
    picture.has_fine_steps = !picture.has_whole_steps && bits.Flag();
    picture.interpolation = bits.Flag() ? kAnyInterpolation : bits.Take(2);
    picture.can_switch_motion = bits.Flag();
    picture.uses_earlier_motion = !stands_errors && set.has_earlier_motion && bits.Flag();
  }
  picture.keeps_old_chances = picture.has_fixed_chances || bits.Flag();

  const bool has_earlier = picture.first_reference != kNoReference;
  const Kept earlier =
      has_earlier ? kept_[picture.references[picture.first_reference]] : Kept{};
  *length_bytes = ReadTiles(set, &bits, &picture);
  ReadQuality(set, &bits, &picture);
  picture.segments = ReadSegments(has_earlier, earlier.segments, &bits);
  picture.changes_quality = picture.quality > 0 && bits.Flag();
  if (picture.changes_quality) {
    picture.quality_step = bits.Take(2);
    picture.changes_filter = bits.Flag();
    if (picture.changes_filter) {
      picture.filter_step = bits.Take(2);
      picture.changes_each_filter = bits.Flag();
    }
  }
  Need(!IsLossless(picture));
  ReadFilter(earlier.filter_changes, &bits, &picture);
  if (set.has_cdef) ReadCdef(&bits, &picture);
  if (set.has_restoration) ReadRestoration(set, &bits, &picture);
  picture.can_choose_transforms = bits.Flag();
  picture.has_two_references = !picture.is_key && bits.Flag();
  picture.has_skip_mode = HasSkipMode(set, picture) && bits.Flag();
  picture.has_warped_motion =
      !picture.is_key && !stands_errors && set.has_warped_motion && bits.Flag();
  picture.has_few_transforms = bits.Flag();
  // No movement of the whole picture, for any of the references (5.9.24).
  if (!picture.is_key) Need(bits.Take(kReferences) == 0);
  return picture;
}

Verdict Filter::Pass(const uint8_t* data, size_t size, SafeFrame* safe) {
  if (is_unfit_) return Verdict::kUnfit;
  try {
    Need(size <= kLongestFrame);
    const Bytes frame{data, size};
    std::optional<Sequence> sequence;
    std::optional<Picture> picture;
    std::vector<SafeFrame::Tile> tiles;
    uint32_t length_bytes = 0;
    for (size_t at = 0; at < size;) {
      const uint8_t first = data[at++];
      const int kind = first >> 3 & 15;
      // No layers, and it says how long it is.
      Need(first == null9::av1::FirstByte(kind));
      const auto length = null9::av1::ReadLength(frame, &at);
      Need(length && *length > 0 && *length <= size - at);
      const Unit unit{data + at, *length};
      at += *length;
      if (kind == null9::av1::kSequenceHeader) {
        Need(!sequence && !picture);
        sequence = ReadSequence(unit);
        continue;
      }
      Reader bits(unit.data, unit.size);
      if (kind == null9::av1::kTileGroup) {
        Need(picture.has_value());
        ReadTileGroup(*picture, length_bytes, &bits, &tiles);
        continue;
      }
      Need(!picture && (kind == null9::av1::kFrame || kind == null9::av1::kFrameHeader));
      const bool is_key = (unit.data[0] >> 5) == 0;
      if (is_key && sequence) sequence_ = sequence;
      if (!sequence_ || !(is_key || has_begun_)) return Verdict::kNeedsKeyFrame;
      // It may come again, but only changes with a key frame.
      Need(!sequence || *sequence == *sequence_);
      picture = ReadPicture(*sequence_, &bits, &length_bytes);
      if (kind == null9::av1::kFrame) {
        bits.Align();
        ReadTileGroup(*picture, length_bytes, &bits, &tiles);
      } else {
        bits.End();
      }
    }
    Need(picture && tiles.size() == picture->tile_widths.size() * picture->tile_heights.size());

    safe->shape = Shape{};
    safe->shape.coded_width = safe->shape.width = static_cast<int>(sequence_->width);
    safe->shape.coded_height = safe->shape.height = static_cast<int>(sequence_->height);
    safe->sequence = *sequence_;
    safe->picture = *picture;
    safe->tiles = std::move(tiles);
    for (size_t i = 0; i < kept_.size(); ++i) {
      if (picture->kept_in >> i & 1) {
        kept_[i] = {picture->order, picture->segments, picture->filter_changes};
      }
    }
    has_begun_ = true;
    return Verdict::kGive;
  } catch (const Lost&) {
    has_begun_ = false;
    return Verdict::kNeedsKeyFrame;
  } catch (const Unfit&) {
    is_unfit_ = true;
    return Verdict::kUnfit;
  }
}

}  // namespace hw_watch::av1
