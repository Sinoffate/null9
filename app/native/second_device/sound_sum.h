// Adds up the sounds that play at the same time.
#pragma once

#include <algorithm>
#include <array>
#include <cstddef>
#include <cstdint>
#include <functional>
#include <utility>
#include <vector>

namespace second_device {

// Frames in 10 ms.
constexpr size_t kPiece = 480;

// WebRTC hands over 10 ms of each track in turn, always on the same thread. So when a track
// comes again, everything of the 10 ms before is there.
class SoundSum {
 public:
  // Two channels in turns, kPiece frames.
  using Take = std::function<void(const int16_t* piece)>;

  explicit SoundSum(Take take) : take_(std::move(take)) {}

  // `source` is any number that tells the tracks apart.
  void Add(uint64_t source, const int16_t* piece) {
    if (std::find(added_.begin(), added_.end(), source) != added_.end())
      HandOver();
    added_.push_back(source);
    for (size_t i = 0; i < sum_.size(); ++i)
      sum_[i] += piece[i];
  }

 private:
  void HandOver() {
    std::array<int16_t, kPiece * 2> out;
    for (size_t i = 0; i < out.size(); ++i)
      out[i] = static_cast<int16_t>(std::clamp(sum_[i], -32768, 32767));
    sum_.fill(0);
    added_.clear();
    take_(out.data());
  }

  const Take take_;
  std::vector<uint64_t> added_;
  std::array<int32_t, kPiece * 2> sum_{};
};

}  // namespace second_device
