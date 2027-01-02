#include "h265_filter.h"

#include <algorithm>

#include "bits.h"

namespace hw_watch::h265 {

namespace {

using References = Sequence::References;

constexpr size_t kMostSlices = 128;
constexpr uint32_t kMostKnownReferences = 64;
// How many of the kept pictures one picture may use.
constexpr ptrdiff_t kMostUsed = 8;
// How many pixels a decoder keeps at most: what six pictures of the largest size have.
constexpr uint64_t kMostKeptPixels = uint64_t{6} * kLargestWidth * kLargestHeight;
// A year of video. Longer streams begin anew.
constexpr int32_t kLastOrder = 1 << 30;
// The media library leaves the start of a frame readable, up to the header of its first slice,
// and counts it in one byte.
constexpr size_t kLongestStart = 255;
constexpr size_t kUnitHeader = 2;

// Nobody refers to the first kind.
constexpr uint8_t kSliceNotKept = 0;
constexpr uint8_t kSlice = 1;
constexpr uint8_t kKeySliceWithLeading = 19;
constexpr uint8_t kKeySlice = 20;
constexpr uint8_t kVideoSet = 32;
constexpr uint8_t kSequenceSet = 33;
constexpr uint8_t kPictureSet = 34;
constexpr uint8_t kDelimiter = 35;
constexpr uint8_t kFiller = 38;
constexpr uint8_t kExtraText = 39;
constexpr uint8_t kExtraTextAfter = 40;

uint8_t TypeOf(const Unit& unit) { return unit.data[0] >> 1 & 63; }

bool IsKey(const Unit& unit) {
  return TypeOf(unit) == kKeySlice || TypeOf(unit) == kKeySliceWithLeading;
}

// How many bits a number below this takes.
int BitsFor(uint32_t count) {
  int bits = 0;
  while ((uint32_t{1} << bits) < count) ++bits;
  return bits;
}

uint32_t Columns(const Sequence& set) {
  return (set.width + (1u << set.largest_block) - 1) >> set.largest_block;
}

uint32_t Rows(const Sequence& set) {
  return (set.height + (1u << set.largest_block) - 1) >> set.largest_block;
}

// Which earlier pictures to keep (7.3.7).
References ReadReferences(Reader* bits, bool is_first, uint32_t pictures) {
  // Not as a change to others.
  if (!is_first) Need(!bits->Flag());
  References references(bits->Number(pictures - 1));
  // None that are shown later.
  bits->Number(0);
  uint32_t back = 0;
  for (auto& reference : references) {
    back += bits->Number((1u << 15) - 1) + 1;
    reference.back = back;
    reference.is_used = bits->Flag();
  }
  Need(std::count_if(references.begin(), references.end(),
                     [](const auto& reference) { return reference.is_used; }) <= kMostUsed);
  return references;
}

void WriteReferences(Writer* bits, bool is_first, const References& references) {
  if (!is_first) bits->Flag(false);
  bits->Number(static_cast<uint32_t>(references.size()));
  bits->Number(0);
  uint32_t back = 0;
  for (const auto& reference : references) {
    bits->Number(reference.back - back - 1);
    bits->Flag(reference.is_used);
    back = reference.back;
  }
}

Sequence ReadSequence(const Unit& unit) {
  Need(unit.size <= kLongestSet);
  Reader bits(unit, kUnitHeader);
  Sequence set;
  // Numbers of sets are always 0, and there is one layer.
  Need(bits.Take(4) == 0);
  Need(bits.Take(3) == 0);
  bits.Flag();
  // The Main profile: 4:2:0 with 8 bits.
  Need(bits.Take(2) == 0);
  set.is_high_tier = bits.Flag();
  Need(bits.Take(5) == 1);
  // Which other profiles it fits, and four promises about interlaced video. We write our own.
  bits.Take(32);
  bits.Take(4);
  Need(bits.Take(32) == 0 && bits.Take(11) == 0);
  bits.Flag();
  set.level = bits.Take(8);
  Need(set.level >= 30 && set.level <= 186);
  bits.Number(0);
  Need(bits.Number(3) == 1);
  set.width = bits.Number(kLargestWidth);
  set.height = bits.Number(kLargestHeight);
  if (bits.Flag()) {
    for (auto& side : set.cut) side = bits.Number(kLargestWidth / 2);
  }
  Need(set.width >= 2 * (set.cut[0] + set.cut[1]) + 16);
  Need(set.height >= 2 * (set.cut[2] + set.cut[3]) + 16);
  bits.Number(0);
  bits.Number(0);
  set.order_bits = bits.Number(12) + 4;
  bits.Flag();
  set.pictures = bits.Number(kMostPictures - 1) + 1;
  Need(uint64_t{set.pictures} * set.width * set.height <= kMostKeptPixels);
  // How far pictures are shown out of their order. We make sure that none is.
  bits.Number(kMostPictures - 1);
  bits.Number(1u << 30);
  set.smallest_block = bits.Number(3) + 3;
  set.largest_block = set.smallest_block + bits.Number(3);
  Need(set.largest_block >= 4 && set.largest_block <= 6);
  const uint32_t block = 1u << set.smallest_block;
  Need(set.width % block == 0 && set.height % block == 0);
  set.smallest_transform = bits.Number(3) + 2;
  Need(set.smallest_transform < set.smallest_block);
  set.largest_transform = set.smallest_transform + bits.Number(3);
  Need(set.largest_transform <= std::min(set.largest_block, 5u));
  set.depth_predicted = bits.Number(set.largest_block - set.smallest_transform);
  set.depth_intra = bits.Number(set.largest_block - set.smallest_transform);
  // Nothing in place of the usual tables.
  Need(!bits.Flag());
  set.has_uneven_parts = bits.Flag();
  set.has_sample_offsets = bits.Flag();
  // No blocks without compression.
  Need(!bits.Flag());
  set.known_references.resize(bits.Number(kMostKnownReferences));
  for (size_t i = 0; i < set.known_references.size(); ++i) {
    set.known_references[i] = ReadReferences(&bits, i == 0, set.pictures);
  }
  // No pictures that are kept for long.
  Need(!bits.Flag());
  set.has_earlier_motion = bits.Flag();
  set.has_strong_smoothing = bits.Flag();
  // What may follow describes colors and timing. We leave it out.
  bits.Flag();
  return set;
}

void WriteProfile(Writer* bits, const Sequence& set) {
  bits->Put(0, 2);
  bits->Flag(set.is_high_tier);
  bits->Put(1, 5);
  // Fits the Main profile and Main 10.
  bits->Put(0x60000000, 32);
  // Whole frames only.
  bits->Put(0b1001, 4);
  bits->Put(0, 32);
  bits->Put(0, 12);
  bits->Put(set.level, 8);
}

// How many pictures to keep, and that none is shown later than it comes.
void WriteOrder(Writer* bits, const Sequence& set) {
  bits->Flag(true);
  bits->Number(set.pictures - 1);
  bits->Number(0);
  bits->Number(0);
}

// The card never asks for this one, but other decoders do.
std::vector<uint8_t> WriteVideoSet(const Sequence& set) {
  Writer bits({kVideoSet << 1, 1});
  bits.Put(0, 4);
  bits.Put(0b11, 2);
  bits.Put(0, 6);
  bits.Put(0, 3);
  bits.Flag(true);
  bits.Put(0xffff, 16);
  WriteProfile(&bits, set);
  WriteOrder(&bits, set);
  bits.Put(0, 6);
  bits.Number(0);
  bits.Flag(false);
  bits.Flag(false);
  return bits.End();
}

std::vector<uint8_t> Write(const Sequence& set) {
  Writer bits({kSequenceSet << 1, 1});
  bits.Put(0, 4);
  bits.Put(0, 3);
  bits.Flag(true);
  WriteProfile(&bits, set);
  bits.Number(0);
  bits.Number(1);
  bits.Number(set.width);
  bits.Number(set.height);
  // Not cut here. We cut the picture ourselves, and so don't depend on the decoder for it.
  bits.Flag(false);
  bits.Number(0);
  bits.Number(0);
  bits.Number(set.order_bits - 4);
  WriteOrder(&bits, set);
  bits.Number(set.smallest_block - 3);
  bits.Number(set.largest_block - set.smallest_block);
  bits.Number(set.smallest_transform - 2);
  bits.Number(set.largest_transform - set.smallest_transform);
  bits.Number(set.depth_predicted);
  bits.Number(set.depth_intra);
  bits.Flag(false);
  bits.Flag(set.has_uneven_parts);
  bits.Flag(set.has_sample_offsets);
  bits.Flag(false);
  bits.Number(static_cast<uint32_t>(set.known_references.size()));
  for (size_t i = 0; i < set.known_references.size(); ++i) {
    WriteReferences(&bits, i == 0, set.known_references[i]);
  }
  bits.Flag(false);
  bits.Flag(set.has_earlier_motion);
  bits.Flag(set.has_strong_smoothing);
  bits.Flag(false);
  bits.Flag(false);
  return bits.End();
}

Picture ReadPicture(const Unit& unit) {
  Need(unit.size <= kLongestSet);
  Reader bits(unit, kUnitHeader);
  Picture set;
  bits.Number(0);
  bits.Number(0);
  // The encoders of AMD set this, but make no such slices.
  set.may_join_slices = bits.Flag();
  // No pictures that are not shown, and nothing extra in the slices.
  Need(bits.Take(4) == 0);
  set.hides_signs = bits.Flag();
  set.has_start_choice = bits.Flag();
  for (auto& count : set.references) count = bits.Number(kMostPictures - 2) + 1;
  set.start_quality = bits.Signed(-26, 25);
  set.is_intra_apart = bits.Flag();
  set.skips_transforms = bits.Flag();
  set.changes_quality = bits.Flag();
  if (set.changes_quality) set.quality_depth = bits.Number(3);
  for (auto& offset : set.color_offset) offset = bits.Signed(-12, 12);
  set.has_color_offsets_in_slices = bits.Flag();
  // No weights, no blocks without loss, no tiles, and no rows that are decoded side by side.
  Need(bits.Take(5) == 0);
  set.filters_across_slices = bits.Flag();
  set.has_deblocking = bits.Flag();
  if (set.has_deblocking) {
    set.can_change_deblocking = bits.Flag();
    set.is_deblocking_off = bits.Flag();
    if (!set.is_deblocking_off) {
      for (auto& offset : set.deblocking) offset = bits.Signed(-6, 6);
    }
  }
  // Nothing in place of the usual tables, and references only in their usual order.
  Need(bits.Take(2) == 0);
  set.merge_level = bits.Number(4) + 2;
  // Nothing extra, here or in the slices.
  Need(bits.Take(2) == 0);
  bits.End();
  return set;
}

std::vector<uint8_t> Write(const Picture& set) {
  Writer bits({kPictureSet << 1, 1});
  bits.Number(0);
  bits.Number(0);
  bits.Flag(set.may_join_slices);
  bits.Put(0, 4);
  bits.Flag(set.hides_signs);
  bits.Flag(set.has_start_choice);
  for (const auto count : set.references) bits.Number(count - 1);
  bits.Signed(set.start_quality);
  bits.Flag(set.is_intra_apart);
  bits.Flag(set.skips_transforms);
  bits.Flag(set.changes_quality);
  if (set.changes_quality) bits.Number(set.quality_depth);
  for (const auto offset : set.color_offset) bits.Signed(offset);
  bits.Flag(set.has_color_offsets_in_slices);
  bits.Put(0, 5);
  bits.Flag(set.filters_across_slices);
  bits.Flag(set.has_deblocking);
  if (set.has_deblocking) {
    bits.Flag(set.can_change_deblocking);
    bits.Flag(set.is_deblocking_off);
    if (!set.is_deblocking_off) {
      for (const auto offset : set.deblocking) bits.Signed(offset);
    }
  }
  bits.Put(0, 2);
  bits.Number(set.merge_level - 2);
  bits.Put(0, 2);
  return bits.End();
}

// What all slices of one picture have in common, but for the first block.
struct SliceStart {
  uint32_t first_block = 0;
  uint32_t order_end = 0;
  References references;
  uint32_t reference_bits = 0;
  bool uses_earlier_motion = false;
};

// Reads everything before the compressed picture (7.3.6.1).
SliceStart ReadSlice(const Unit& unit, const Sequence& sequence, const Picture& picture) {
  const bool is_key = IsKey(unit);
  Reader bits(unit, kUnitHeader);
  SliceStart start;
  const bool is_first = bits.Flag();
  // Whether to show what came before a key frame. We always have.
  if (is_key) bits.Flag();
  bits.Number(0);
  if (!is_first) {
    if (picture.may_join_slices) Need(!bits.Flag());
    const uint32_t blocks = Columns(sequence) * Rows(sequence);
    start.first_block = bits.Take(BitsFor(blocks));
    Need(start.first_block > 0 && start.first_block < blocks);
  }
  // Only slices made from earlier pictures (P) or from nothing else (I).
  const uint32_t type = bits.Number(2);
  Need(type == 2 || (type == 1 && !is_key));
  const bool is_predicted = type == 1;

  if (!is_key) {
    start.order_end = bits.Take(static_cast<int>(sequence.order_bits));
    const auto known = static_cast<uint32_t>(sequence.known_references.size());
    if (!bits.Flag()) {
      const uint32_t before = bits.taken();
      start.references = ReadReferences(&bits, known == 0, sequence.pictures);
      start.reference_bits = bits.taken() - before;
    } else {
      Need(known > 0);
      const uint32_t which = bits.Take(BitsFor(known));
      Need(which < known);
      start.references = sequence.known_references[which];
    }
    if (sequence.has_earlier_motion) start.uses_earlier_motion = bits.Flag();
  }
  bool is_smoothed = false;
  if (sequence.has_sample_offsets) is_smoothed = bits.Take(2) != 0;

  if (is_predicted) {
    uint32_t references = picture.references[0];
    if (bits.Flag()) references = bits.Number(kMostPictures - 2) + 1;
    Need(std::any_of(start.references.begin(), start.references.end(),
                     [](const auto& reference) { return reference.is_used; }));
    if (picture.has_start_choice) bits.Flag();
    if (start.uses_earlier_motion && references > 1) bits.Number(references - 1);
    bits.Number(4);
  }

  const int32_t quality = 26 + picture.start_quality + bits.Signed(-51, 51);
  Need(quality >= 0 && quality <= 51);
  if (picture.has_color_offsets_in_slices) {
    for (const auto offset : picture.color_offset) {
      const int32_t whole = offset + bits.Signed(-12, 12);
      Need(whole >= -12 && whole <= 12);
    }
  }
  bool is_deblocking_off = picture.is_deblocking_off;
  if (picture.can_change_deblocking && bits.Flag()) {
    is_deblocking_off = bits.Flag();
    if (!is_deblocking_off) {
      bits.Signed(-6, 6);
      bits.Signed(-6, 6);
    }
  }
  if (picture.filters_across_slices && (is_smoothed || !is_deblocking_off)) bits.Flag();
  bits.Align();
  // Something has to follow.
  Need(bits.HasMore());
  return start;
}

bool IsSame(const References& a, const References& b) {
  return std::equal(a.begin(), a.end(), b.begin(), b.end(), [](const auto& one, const auto& two) {
    return one.back == two.back && one.is_used == two.is_used;
  });
}

Shape ShapeOf(const Sequence& set) {
  Shape shape;
  shape.coded_width = static_cast<int>(set.width);
  shape.coded_height = static_cast<int>(set.height);
  shape.left = static_cast<int>(set.cut[0] * 2);
  shape.top = static_cast<int>(set.cut[2] * 2);
  shape.width = shape.coded_width - static_cast<int>((set.cut[0] + set.cut[1]) * 2);
  shape.height = shape.coded_height - static_cast<int>((set.cut[2] + set.cut[3]) * 2);
  return shape;
}

// The whole order of a picture that only gives its last bits: the closest to the one from which
// it counts (8.3.1).
int32_t OrderOf(uint32_t end, int32_t counted, uint32_t order_bits) {
  const int32_t round = 1 << order_bits;
  const int32_t last = counted % round;
  int32_t order = counted - last + static_cast<int32_t>(end);
  if (static_cast<int32_t>(end) < last && last - static_cast<int32_t>(end) >= round / 2) {
    order += round;
  } else if (static_cast<int32_t>(end) > last && static_cast<int32_t>(end) - last > round / 2) {
    order -= round;
  }
  return order;
}

}  // namespace

Verdict Filter::Pass(const uint8_t* data, size_t size, SafeFrame* safe) {
  if (is_unfit_) return Verdict::kUnfit;
  try {
    std::optional<Sequence> sequence;
    std::optional<Picture> picture;
    std::vector<Unit> slices;
    for (const Unit& unit : Split(data, size)) {
      // One layer, and nothing that could be left out.
      Need(unit.size > kUnitHeader && (unit.data[0] & 0x81) == 0 && unit.data[1] == 1);
      switch (TypeOf(unit)) {
        case kSequenceSet:
          Need(!sequence && slices.empty());
          sequence = ReadSequence(unit);
          break;
        case kPictureSet:
          Need(!picture && slices.empty());
          picture = ReadPicture(unit);
          break;
        case kSliceNotKept:
        case kSlice:
        case kKeySliceWithLeading:
        case kKeySlice:
          Need(slices.size() < kMostSlices);
          Need(slices.empty() || TypeOf(slices.front()) == TypeOf(unit));
          slices.push_back(unit);
          break;
        case kVideoSet:
        case kDelimiter:
        case kFiller:
        case kExtraText:
        case kExtraTextAfter:
          // Nothing here reads them, and they go no further.
          break;
        default:
          throw Unfit{};
      }
    }
    Need(!slices.empty());
    Need(static_cast<size_t>(slices.front().data - data) + kUnitHeader <= kLongestStart);

    const bool is_key = IsKey(slices.front());
    if (is_key) {
      if (sequence) {
        // A new one makes the old picture set useless.
        if (sequence_ && Write(*sequence_) != Write(*sequence)) picture_.reset();
        sequence_ = sequence;
      }
      if (picture) picture_ = picture;
      if (!sequence_ || !picture_) {
        // Also the end of the stream before it, whose sets are gone.
        has_begun_ = false;
        return Verdict::kNeedsKeyFrame;
      }
      Need(picture_->quality_depth <= sequence_->largest_block - sequence_->smallest_block);
      Need(picture_->merge_level <= sequence_->largest_block);
    } else {
      if (!has_begun_) return Verdict::kNeedsKeyFrame;
      // They may come again, but only change with a key frame.
      Need(!sequence || (Write(*sequence_) == Write(*sequence) &&
                         ShapeOf(*sequence_) == ShapeOf(*sequence)));
      Need(!picture || Write(*picture_) == Write(*picture));
    }

    // One whole picture, from its top to its bottom.
    std::optional<SliceStart> first;
    uint32_t last_block = 0;
    for (const Unit& unit : slices) {
      SliceStart start = ReadSlice(unit, *sequence_, *picture_);
      if (!first) {
        Need(start.first_block == 0);
        first = std::move(start);
        continue;
      }
      Need(start.first_block > last_block && start.order_end == first->order_end &&
           start.reference_bits == first->reference_bits &&
           start.uses_earlier_motion == first->uses_earlier_motion &&
           IsSame(start.references, first->references));
      last_block = start.first_block;
    }

    int32_t order = 0;
    std::vector<int32_t> kept;
    if (!is_key) {
      order = OrderOf(first->order_end, counted_order_, sequence_->order_bits);
      Need(order > last_order_ && order <= kLastOrder);
      for (const auto& reference : first->references) {
        const int32_t its_order = order - static_cast<int32_t>(reference.back);
        if (std::find(kept_.begin(), kept_.end(), its_order) != kept_.end()) {
          kept.push_back(its_order);
        } else if (reference.is_used) {
          // A frame got lost on the way.
          has_begun_ = false;
          return Verdict::kNeedsKeyFrame;
        }
      }
    }

    safe->is_key = is_key;
    safe->shape = ShapeOf(*sequence_);
    safe->sequence = *sequence_;
    safe->picture = *picture_;
    safe->order = order;
    safe->reference_bits = first->reference_bits;
    safe->references.clear();
    for (const auto& reference : first->references) {
      const int32_t its_order = order - static_cast<int32_t>(reference.back);
      if (std::find(kept.begin(), kept.end(), its_order) != kept.end()) {
        safe->references.push_back(reference);
      }
    }
    safe->data.clear();
    safe->data.reserve(size + 3 * kLongestSet);
    if (is_key) {
      Append(&safe->data, WriteVideoSet(*sequence_));
      Append(&safe->data, Write(*sequence_));
      Append(&safe->data, Write(*picture_));
    }
    safe->slices.clear();
    for (const Unit& unit : slices) {
      Append(&safe->data, {0, 0, 0, 1});
      safe->slices.push_back({safe->data.size(), unit.size});
      safe->data.insert(safe->data.end(), unit.data, unit.data + unit.size);
    }

    kept.push_back(order);
    kept_ = std::move(kept);
    last_order_ = order;
    if (TypeOf(slices.front()) != kSliceNotKept) counted_order_ = order;
    has_begun_ = true;
    return Verdict::kGive;
  } catch (const Unfit&) {
    is_unfit_ = true;
    return Verdict::kUnfit;
  }
}

}  // namespace hw_watch::h265
