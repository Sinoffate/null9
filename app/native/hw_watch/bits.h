// Reads and writes the bits of video, for the filters. H.264 and H.265 have this in common.
#pragma once

#include <cstddef>
#include <cstdint>
#include <initializer_list>
#include <utility>
#include <vector>

namespace hw_watch {

// Thrown for everything that is damaged or that we do not let through. It never leaves
// the filters.
struct Unfit {};

inline void Need(bool is_right) {
  if (!is_right) throw Unfit{};
}

// More than a whole second at the highest bitrate that a server can allow.
constexpr size_t kLongestFrame = 16 * 1024 * 1024;
constexpr size_t kLongestSet = 256;

struct Unit {
  const uint8_t* data;
  size_t size;
};

// The parts of a frame. Each one begins after the bytes 0, 0, 1.
inline std::vector<Unit> Split(const uint8_t* data, size_t size) {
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
  // The first bytes of a part say which one it is.
  Reader(const Unit& unit, size_t first_bytes) : unit_(unit), at_(first_bytes) {}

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

  // For the end of what stands before a compressed picture: a 1, and zeros to the next byte.
  void Align() {
    Need(Flag());
    while (bit_ != 0) Need(TakeOne() == 0);
  }

  // How many bits it has read.
  uint32_t taken() const { return taken_; }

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
    ++taken_;
    if (++bit_ == 8) {
      bit_ = 0;
      ++at_;
      zeros_ = byte == 0 ? zeros_ + 1 : 0;
    }
    return value;
  }

  Unit unit_;
  size_t at_;
  int bit_ = 0;
  uint32_t taken_ = 0;
  int zeros_ = 0;
};

class Writer {
 public:
  explicit Writer(std::initializer_list<uint8_t> first) : data_{0, 0, 0, 1} {
    data_.insert(data_.end(), first);
  }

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

inline void Append(std::vector<uint8_t>* to, const std::vector<uint8_t>& what) {
  to->insert(to->end(), what.begin(), what.end());
}

}  // namespace hw_watch
