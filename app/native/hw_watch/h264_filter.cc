#include "h264_filter.h"

#include <algorithm>
#include <utility>

namespace hw_watch {

namespace {

using h264::Picture;
using h264::Sequence;

// Thrown for everything that is damaged or that we do not let through. It never leaves this
// file.
struct Unfit {};

void Need(bool is_right) {
  if (!is_right) throw Unfit{};
}

// More than a whole second at the highest bitrate that a server can allow.
constexpr size_t kLongestFrame = 16 * 1024 * 1024;
constexpr size_t kLongestSet = 256;
// Encoders of shares make one slice, or one for each of their threads.
constexpr size_t kMostSlices = 128;
constexpr uint32_t kMostPictureSets = 8;
constexpr uint32_t kMostReferences = 16;
// How many blocks of 16 x 16 pixels a decoder keeps at most, at level 5.1.
constexpr uint32_t kMostKeptBlocks = 184320;

constexpr uint8_t kSlice = 1;
constexpr uint8_t kKeySlice = 5;
constexpr uint8_t kExtraText = 6;
constexpr uint8_t kSequenceSet = 7;
constexpr uint8_t kPictureSet = 8;
constexpr uint8_t kDelimiter = 9;
constexpr uint8_t kFiller = 12;

struct Unit {
  const uint8_t* data;
  size_t size;

  uint8_t type() const { return data[0] & 31; }
  uint8_t importance() const { return data[0] >> 5 & 3; }
};

// The parts of a frame. Each one begins after the bytes 0, 0, 1.
std::vector<Unit> Split(const uint8_t* data, size_t size) {
  Need(size <= kLongestFrame);
  std::vector<Unit> units;
  size_t begin = 0;
  bool is_inside = false;
  const auto end_at = [&](size_t end) {
    if (!is_inside) return;
    // Zeros before the next start belong to no part.
    while (end > begin && data[end - 1] == 0) --end;
    if (end > begin) units.push_back({data + begin, end - begin});
  };
  size_t zeros = 0;
  for (size_t at = 0; at < size; ++at) {
    if (data[at] == 0) {
      ++zeros;
      continue;
    }
    if (zeros >= 2 && data[at] == 1) {
      end_at(at - zeros);
      begin = at + 1;
      is_inside = true;
    } else if (is_inside && at > begin) {
      // Encoders put a 3 after two zeros if anything up to 3 would come next.
      Need(zeros < 2 || (zeros == 2 && data[at] >= 3));
    }
    zeros = 0;
  }
  end_at(size);
  return units;
}

// Reads bits, without the 3 that encoders put after two zeros.
class Reader {
 public:
  explicit Reader(const Unit& unit) : unit_(unit) {}

  uint32_t Take(int count) {
    uint32_t value = 0;
    for (int i = 0; i < count; ++i) value = value << 1 | TakeOne();
    return value;
  }

  bool Flag() { return TakeOne() != 0; }

  // A number whose length depends on its size, "ue(v)".
  uint32_t Number(uint32_t most) {
    int zeros = 0;
    while (TakeOne() == 0) Need(++zeros < 32);
    const uint32_t value = (uint32_t{1} << zeros) - 1 + Take(zeros);
    Need(value <= most);
    return value;
  }

  // The same with a sign, "se(v)".
  int32_t Signed(int32_t least, int32_t most) {
    const uint32_t number = Number(1u << 30);
    const auto half = static_cast<int32_t>((number + 1) / 2);
    const int32_t value = number % 2 ? half : -half;
    Need(value >= least && value <= most);
    return value;
  }

  // Whether anything but the last 1 and the zeros after it is left.
  bool HasMore() const {
    Reader rest = *this;
    if (!rest.HasBit()) return false;
    rest.TakeOne();
    while (rest.HasBit()) {
      if (rest.TakeOne()) return true;
    }
    return false;
  }

  // For the end of a parameter set.
  void End() {
    Need(Flag());
    while (HasBit()) Need(TakeOne() == 0);
  }

 private:
  // Steps over a 3 that is not part of the values.
  bool HasBit() {
    if (bit_ == 0 && at_ < unit_.size && zeros_ >= 2 && unit_.data[at_] == 3) {
      ++at_;
      zeros_ = 0;
    }
    return at_ < unit_.size;
  }

  uint32_t TakeOne() {
    Need(HasBit());
    const uint8_t byte = unit_.data[at_];
    const uint32_t value = byte >> (7 - bit_) & 1;
    if (++bit_ == 8) {
      bit_ = 0;
      ++at_;
      zeros_ = byte == 0 ? zeros_ + 1 : 0;
    }
    return value;
  }

  Unit unit_;
  // The first byte says which part it is.
  size_t at_ = 1;
  int bit_ = 0;
  int zeros_ = 0;
};

class Writer {
 public:
  explicit Writer(uint8_t first) : data_{0, 0, 0, 1, first} {}

  void Put(uint32_t value, int count) {
    for (int i = count - 1; i >= 0; --i) {
      byte_ = static_cast<uint8_t>(byte_ << 1 | (value >> i & 1));
      if (++bits_ == 8) {
        PutByte(byte_);
        byte_ = 0;
        bits_ = 0;
      }
    }
  }

  void Flag(bool value) { Put(value ? 1 : 0, 1); }

  void Number(uint32_t value) {
    int length = 0;
    while ((uint64_t{value} + 1) >> (length + 1)) ++length;
    Put(0, length);
    Put(value + 1, length + 1);
  }

  void Signed(int32_t value) {
    Number(value > 0 ? static_cast<uint32_t>(value) * 2 - 1 : static_cast<uint32_t>(-value) * 2);
  }

  std::vector<uint8_t> End() {
    Flag(true);
    while (bits_ != 0) Flag(false);
    return std::move(data_);
  }

 private:
  void PutByte(uint8_t byte) {
    if (zeros_ >= 2 && byte <= 3) {
      data_.push_back(3);
      zeros_ = 0;
    }
    data_.push_back(byte);
    zeros_ = byte == 0 ? zeros_ + 1 : 0;
  }

  std::vector<uint8_t> data_;
  uint8_t byte_ = 0;
  int bits_ = 0;
  int zeros_ = 0;
};

constexpr uint32_t kBaseline = 66;
constexpr uint32_t kMain = 77;
constexpr uint32_t kHigh = 100;

Sequence ReadSequence(const Unit& unit) {
  Need(unit.size <= kLongestSet);
  Reader bits(unit);
  Sequence set;
  set.profile = bits.Take(8);
  Need(set.profile == kBaseline || set.profile == kMain || set.profile == kHigh);
  set.constraints = bits.Take(8);
  set.level = bits.Take(8);
  Need(set.level >= 9 && set.level <= 62);
  // Its number. One is enough for any stream of ours.
  bits.Number(0);
  if (set.profile == kHigh) {
    // Only 4:2:0 with 8 bits, and nothing in place of the usual tables.
    Need(bits.Number(3) == 1);
    bits.Number(0);
    bits.Number(0);
    Need(!bits.Flag());
    Need(!bits.Flag());
  }
  set.frame_number_bits = bits.Number(12) + 4;
  set.order_type = bits.Number(2);
  // Hardly any encoder uses 1.
  Need(set.order_type != 1);
  if (set.order_type == 0) set.order_bits = bits.Number(12) + 4;
  set.references = bits.Number(kMostReferences);
  set.may_skip_numbers = bits.Flag();
  set.columns = bits.Number(kLargestWidth / 16 - 1) + 1;
  set.rows = bits.Number(kLargestHeight / 16 - 1) + 1;
  Need(set.references * set.columns * set.rows <= kMostKeptBlocks);
  // No interlaced video.
  Need(bits.Flag());
  set.is_direct_8x8 = bits.Flag();
  if (bits.Flag()) {
    for (auto& side : set.cut) side = bits.Number(kLargestWidth / 2);
  }
  Need(set.columns * 8 >= set.cut[0] + set.cut[1] + 8);
  Need(set.rows * 8 >= set.cut[2] + set.cut[3] + 8);
  // What may follow describes colors and timing. We write our own.
  bits.Flag();
  return set;
}

std::vector<uint8_t> Write(const Sequence& set) {
  Writer bits(0x67);
  bits.Put(set.profile, 8);
  // We let nothing through that only the full Baseline profile has, so this promise is true,
  // and decoders without that profile can take the stream.
  const uint32_t promise = set.profile == kBaseline ? 0x40 : 0;
  bits.Put((set.constraints & 0xfc) | promise, 8);
  // Decoders refuse higher levels, but only need to know how much to keep, which we checked.
  bits.Put(std::min(set.level, uint32_t{51}), 8);
  bits.Number(0);
  if (set.profile == kHigh) {
    bits.Number(1);
    bits.Number(0);
    bits.Number(0);
    bits.Flag(false);
    bits.Flag(false);
  }
  bits.Number(set.frame_number_bits - 4);
  bits.Number(set.order_type);
  if (set.order_type == 0) bits.Number(set.order_bits - 4);
  bits.Number(set.references);
  bits.Flag(set.may_skip_numbers);
  bits.Number(set.columns - 1);
  bits.Number(set.rows - 1);
  bits.Flag(true);
  bits.Flag(set.is_direct_8x8);
  // Not cut here. We cut the picture ourselves, and so don't depend on the decoder for it.
  bits.Flag(false);

  // Describes how it is used. All of it is left out but the last part, which says that no
  // picture is shown later than it comes. Without that, decoders hold some back.
  bits.Flag(true);
  bits.Put(0, 4);
  bits.Flag(false);
  bits.Put(0, 2);
  bits.Flag(false);
  bits.Flag(true);
  bits.Flag(true);
  bits.Number(0);
  bits.Number(0);
  bits.Number(16);
  bits.Number(16);
  bits.Number(0);
  bits.Number(std::max(set.references, uint32_t{1}));
  return bits.End();
}

Picture ReadPicture(const Unit& unit) {
  Need(unit.size <= kLongestSet);
  Reader bits(unit);
  Picture set;
  set.id = bits.Number(kMostPictureSets - 1);
  bits.Number(0);
  set.is_cabac = bits.Flag();
  set.has_order_in_frame = bits.Flag();
  // Slices in a free order.
  bits.Number(0);
  for (auto& count : set.references) count = bits.Number(kMostReferences - 1) + 1;
  set.is_weighted = bits.Flag();
  set.weighted_both_ways = bits.Take(2);
  Need(set.weighted_both_ways <= 2);
  set.start_quality = bits.Signed(-26, 25);
  set.start_quality_switching = bits.Signed(-26, 25);
  set.color_offset = set.second_color_offset = bits.Signed(-12, 12);
  set.has_deblocking = bits.Flag();
  set.is_intra_apart = bits.Flag();
  // Spare copies of slices.
  Need(!bits.Flag());
  if (bits.HasMore()) {
    set.has_more = true;
    set.is_8x8 = bits.Flag();
    Need(!bits.Flag());
    set.second_color_offset = bits.Signed(-12, 12);
  }
  bits.End();
  return set;
}

std::vector<uint8_t> Write(const Picture& set) {
  Writer bits(0x68);
  bits.Number(set.id);
  bits.Number(0);
  bits.Flag(set.is_cabac);
  bits.Flag(set.has_order_in_frame);
  bits.Number(0);
  for (const auto count : set.references) bits.Number(count - 1);
  bits.Flag(set.is_weighted);
  bits.Put(set.weighted_both_ways, 2);
  bits.Signed(set.start_quality);
  bits.Signed(set.start_quality_switching);
  bits.Signed(set.color_offset);
  bits.Flag(set.has_deblocking);
  bits.Flag(set.is_intra_apart);
  bits.Flag(false);
  if (set.has_more) {
    bits.Flag(set.is_8x8);
    bits.Flag(false);
    bits.Signed(set.second_color_offset);
  }
  return bits.End();
}

// What all slices of one picture have in common.
struct SliceStart {
  uint32_t first_block;
  uint32_t frame_number;
  uint32_t key_number;
  uint32_t order;
};

// Reads everything before the compressed picture (7.3.3).
SliceStart ReadSlice(const Unit& unit, const Sequence& sequence,
                     const std::map<uint32_t, Picture>& pictures) {
  const bool is_key = unit.type() == kKeySlice;
  Need(!is_key || unit.importance() != 0);
  Reader bits(unit);
  SliceStart start = {};
  start.first_block = bits.Number(sequence.columns * sequence.rows - 1);
  // Only slices made from earlier pictures (P) or from nothing else (I).
  const uint32_t type = bits.Number(9) % 5;
  Need(type == 2 || (type == 0 && !is_key));
  const bool is_predicted = type == 0;
  const auto found = pictures.find(bits.Number(kMostPictureSets - 1));
  Need(found != pictures.end());
  const Picture& picture = found->second;
  start.frame_number = bits.Take(static_cast<int>(sequence.frame_number_bits));
  Need(!is_key || start.frame_number == 0);
  if (is_key) start.key_number = bits.Number(65535);
  if (sequence.order_type == 0) {
    start.order = bits.Take(static_cast<int>(sequence.order_bits));
    if (picture.has_order_in_frame) bits.Signed(-(1 << 29), 1 << 29);
  }

  if (is_predicted) {
    uint32_t references = picture.references[0];
    if (bits.Flag()) references = bits.Number(kMostReferences - 1) + 1;
    Need(references <= kMostReferences && sequence.references > 0);
    if (bits.Flag()) {
      // The order in which it uses them.
      const uint32_t most = 1u << sequence.frame_number_bits;
      for (uint32_t i = 0;; ++i) {
        const uint32_t what = bits.Number(3);
        if (what == 3) break;
        Need(i < references);
        bits.Number(what == 2 ? kMostReferences - 1 : most - 1);
      }
    }
    if (picture.is_weighted) {
      bits.Number(7);
      bits.Number(7);
      for (uint32_t i = 0; i < references; ++i) {
        if (bits.Flag()) {
          bits.Signed(-128, 127);
          bits.Signed(-128, 127);
        }
        if (bits.Flag()) {
          for (int part = 0; part < 4; ++part) bits.Signed(-128, 127);
        }
      }
    }
  }

  if (is_key) {
    bits.Take(2);
  } else if (unit.importance() != 0 && bits.Flag()) {
    // Which pictures to keep.
    for (uint32_t i = 0;; ++i) {
      const uint32_t what = bits.Number(6);
      if (what == 0) break;
      Need(i < 2 * kMostReferences + 2);
      if (what == 1 || what == 3) bits.Number((1u << sequence.frame_number_bits) - 1);
      if (what == 2 || what == 3 || what == 6) bits.Number(kMostReferences - 1);
      if (what == 4) bits.Number(kMostReferences);
    }
  }
  if (picture.is_cabac && is_predicted) bits.Number(2);
  const int32_t quality = 26 + picture.start_quality + bits.Signed(-51, 51);
  Need(quality >= 0 && quality <= 51);
  if (picture.has_deblocking && bits.Number(2) != 1) {
    bits.Signed(-6, 6);
    bits.Signed(-6, 6);
  }
  // Something has to follow.
  Need(bits.HasMore());
  return start;
}

Shape ShapeOf(const Sequence& set) {
  Shape shape;
  shape.coded_width = static_cast<int>(set.columns * 16);
  shape.coded_height = static_cast<int>(set.rows * 16);
  shape.left = static_cast<int>(set.cut[0] * 2);
  shape.top = static_cast<int>(set.cut[2] * 2);
  shape.width = shape.coded_width - static_cast<int>((set.cut[0] + set.cut[1]) * 2);
  shape.height = shape.coded_height - static_cast<int>((set.cut[2] + set.cut[3]) * 2);
  return shape;
}

template <typename Set>
bool IsSame(const Set& a, const Set& b) {
  return Write(a) == Write(b);
}

void Append(std::vector<uint8_t>* to, const std::vector<uint8_t>& what) {
  to->insert(to->end(), what.begin(), what.end());
}

}  // namespace

Verdict Filter::Pass(const uint8_t* data, size_t size, SafeFrame* safe) {
  if (is_unfit_) return Verdict::kUnfit;
  try {
    std::optional<Sequence> sequence;
    std::map<uint32_t, Picture> pictures;
    std::vector<Unit> slices;
    for (const Unit& unit : Split(data, size)) {
      Need((unit.data[0] & 0x80) == 0);
      switch (unit.type()) {
        case kSequenceSet:
          Need(!sequence);
          sequence = ReadSequence(unit);
          break;
        case kPictureSet: {
          const Picture picture = ReadPicture(unit);
          Need(pictures.emplace(picture.id, picture).second);
          break;
        }
        case kSlice:
        case kKeySlice:
          Need(slices.size() < kMostSlices);
          Need(slices.empty() || (slices.front().type() == unit.type() &&
                                  (slices.front().importance() == 0) == (unit.importance() == 0)));
          slices.push_back(unit);
          break;
        case kExtraText:
        case kDelimiter:
        case kFiller:
          // No decoder needs them.
          break;
        default:
          throw Unfit{};
      }
    }
    Need(!slices.empty());

    const bool is_key = slices.front().type() == kKeySlice;
    if (is_key) {
      if (sequence) {
        // A new one makes the old picture sets useless.
        if (sequence_ && !IsSame(*sequence_, *sequence)) pictures_.clear();
        sequence_ = sequence;
      }
      for (const auto& [id, picture] : pictures) pictures_[id] = picture;
      if (!sequence_ || pictures_.empty()) return Verdict::kNeedsKeyFrame;
    } else {
      if (!has_begun_) return Verdict::kNeedsKeyFrame;
      // They may come again, but only change with a key frame.
      Need(!sequence ||
           (IsSame(*sequence_, *sequence) && ShapeOf(*sequence_) == ShapeOf(*sequence)));
      for (const auto& [id, picture] : pictures) {
        const auto known = pictures_.find(id);
        Need(known != pictures_.end() && IsSame(known->second, picture));
      }
    }

    // One whole picture, from its top to its bottom.
    std::optional<SliceStart> first;
    uint32_t last_block = 0;
    for (const Unit& unit : slices) {
      const SliceStart start = ReadSlice(unit, *sequence_, pictures_);
      if (!first) {
        Need(start.first_block == 0);
        first = start;
      } else {
        Need(start.first_block > last_block && start.frame_number == first->frame_number &&
             start.key_number == first->key_number && start.order == first->order);
      }
      last_block = start.first_block;
    }

    safe->is_key = is_key;
    safe->shape = ShapeOf(*sequence_);
    safe->data.clear();
    safe->data.reserve(size + 2 * kLongestSet);
    if (is_key) {
      Append(&safe->data, Write(*sequence_));
      for (const auto& [id, picture] : pictures_) Append(&safe->data, Write(picture));
    }
    for (const Unit& unit : slices) {
      Append(&safe->data, {0, 0, 0, 1});
      safe->data.insert(safe->data.end(), unit.data, unit.data + unit.size);
    }
    has_begun_ = true;
    return Verdict::kGive;
  } catch (const Unfit&) {
    is_unfit_ = true;
    return Verdict::kUnfit;
  }
}

}  // namespace hw_watch
