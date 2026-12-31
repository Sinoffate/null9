// Plays what the other person sends. Two sound cards never run at the same speed, and packets come
// earlier or later, so this keeps a small wait and stays at it by playing up to 0.1% faster or slower.
#pragma once

#include <opus/opus.h>

#include <algorithm>
#include <array>
#include <atomic>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <numbers>
#include <vector>

constexpr int RATE = 48000;
constexpr int FRAME = 120;  // 2.5 ms, the shortest that Opus has.
constexpr int PACKED = 80;  // Bytes for each frame, always the same: 256 kbit/s.

// Reads between samples with a short windowed sinc.
class Between {
 public:
  static constexpr int TAPS = 16, STEPS = 512;
  Between() {
    for (int step = 0; step <= STEPS; step++) {
      double sum = 0;
      auto &row = table_[static_cast<size_t>(step)];
      for (int tap = 0; tap < TAPS; tap++) {
        const double x = tap - (TAPS / 2 - 1) - static_cast<double>(step) / STEPS;
        const double angle = std::numbers::pi * x;
        const double window = 0.42 + 0.5 * std::cos(2 * angle / TAPS) + 0.08 * std::cos(4 * angle / TAPS);
        row[static_cast<size_t>(tap)] = static_cast<float>((x == 0 ? 1 : std::sin(angle) / angle) * window);
        sum += row[static_cast<size_t>(tap)];
      }
      for (float &value : row) value /= static_cast<float>(sum);
    }
  }
  // `get(i)` gives the sample i places from the one before the wanted point.
  template <typename Get>
  float read(double fraction, Get get) const {
    const double place = fraction * STEPS;
    const auto step = std::min<size_t>(static_cast<size_t>(place), STEPS - 1);
    const auto part = static_cast<float>(place - static_cast<double>(step));
    float sum = 0;
    for (size_t tap = 0; tap < TAPS; tap++) {
      const float weight = table_[step][tap] + part * (table_[step + 1][tap] - table_[step][tap]);
      sum += weight * get(static_cast<int>(tap) - (TAPS / 2 - 1));
    }
    return sum;
  }

 private:
  std::array<std::array<float, TAPS>, STEPS + 1> table_{};
};

class Player {
 public:
  static constexpr int LEAST_WAIT = RATE / 500, MOST_WAIT = RATE / 25;  // 2 and 40 ms.
  std::atomic<int64_t> arrived{0}, late{0}, gaps{0}, filled{0}, played{0}, jumps{0};
  std::atomic<int64_t> first{-1}, newest{-1};
  std::atomic<int> wait{LEAST_WAIT};  // Samples between the usual latest packet and the moment that it is needed.
  std::atomic<double> speed{1};

  Player() {
    int error = 0;
    decoder_ = opus_decoder_create(RATE, 2, &error);
    if (error) std::abort();
    margins_.reserve(RATE);
  }
  ~Player() { opus_decoder_destroy(decoder_); }
  Player(const Player &) = delete;
  Player &operator=(const Player &) = delete;

  // From the network.
  void got(uint32_t number, const uint8_t *data) {
    Slot &slot = slots_[number % SLOTS];
    if (slot.number == number || number + int64_t{SLOTS} <= newest) return;  // Twice, or from long ago.
    slot.number = -1;
    std::memcpy(slot.data.data(), data, PACKED);
    slot.number = number;
    if (first < 0) first = number;
    if (number > newest) newest = number;
    if (number < needed_) late++;
    arrived++;
  }

  // From the sound card: the next `count` samples, left and right in turn.
  void pull(float *out, int count) {
    if (!started_) {
      if (arrived < 200) { std::fill_n(out, count * 2, 0.f); return; }  // Half a second to get to know the network.
      at_ = static_cast<double>((newest + 1) * FRAME - count - AHEAD - 2 * wait);  // Rather late than early. `steer` finds the place.
      start_decoding();
      started_ = true;
    }
    const double step = speed;
    const auto last = static_cast<int64_t>(at_ + count * step) + AHEAD;
    margins_.push_back(static_cast<float>((newest + 1) * FRAME - last));
    while (decoded_ < last) decode();
    for (int i = 0; i < count; i++, at_ += step) {
      const auto whole = static_cast<int64_t>(at_);
      for (int64_t side = 0; side < 2; side++)
        out[i * 2 + side] = between_.read(at_ - static_cast<double>(whole),
                                          [&](int j) { return ring_[static_cast<size_t>((whole + j) & (RING - 1)) * 2 + static_cast<size_t>(side)]; });
    }
    if ((since_ += count) >= RATE / 2) steer();
  }

 private:
  struct Slot {
    std::atomic<int64_t> number{-1};
    std::array<uint8_t, PACKED> data{};
  };
  static constexpr size_t SLOTS = 512;
  static constexpr int64_t RING = 1 << 13;
  static constexpr int AHEAD = Between::TAPS / 2 + 1;
  std::vector<Slot> slots_ = std::vector<Slot>(SLOTS);
  std::vector<float> ring_ = std::vector<float>(RING * 2), margins_;
  std::array<float, FRAME * 2> pcm_{};
  Between between_;
  OpusDecoder *decoder_ = nullptr;
  std::atomic<int64_t> needed_{0};  // Packets below this number are too late.
  double at_ = 0;                   // The next sample to play, counted as the sender counts.
  int64_t decoded_ = 0;
  bool started_ = false, in_gap_ = false;
  int since_ = 0, windows_ = 0;
  int64_t late_before_ = 0;

  void start_decoding() { decoded_ = (static_cast<int64_t>(at_) / FRAME - 1) * FRAME; }

  void decode() {
    const int64_t number = decoded_ / FRAME;
    needed_ = number + 1;
    Slot &slot = slots_[static_cast<size_t>(number) % SLOTS];
    const bool here = slot.number == number;
    played++;
    if (!here) {
      filled++;
      if (!in_gap_) gaps++;
    }
    in_gap_ = !here;
    // Without a packet, Opus fills in from what came before.
    if (opus_decode_float(decoder_, here ? slot.data.data() : nullptr, here ? PACKED : 0, pcm_.data(), FRAME, 0) != FRAME)
      pcm_.fill(0);
    for (size_t i = 0; i < FRAME; i++) {
      const auto place = static_cast<size_t>((decoded_ + static_cast<int64_t>(i)) & (RING - 1)) * 2;
      ring_[place] = pcm_[i * 2];
      ring_[place + 1] = pcm_[i * 2 + 1];
    }
    decoded_ += FRAME;
  }

  // Twice a second: how early did the packets come, without the very latest few?
  void steer() {
    const auto place = margins_.begin() + static_cast<std::ptrdiff_t>(margins_.size() / 50);
    std::nth_element(margins_.begin(), place, margins_.end());
    const double off = static_cast<double>(*place) - wait;
    margins_.clear();
    since_ = 0;
    // Too many packets come late, or something stood still for 10 ms. So go straight to the right place.
    if (off < -wait || off > RATE / 100) {
      at_ = std::max(static_cast<double>(2 * FRAME), at_ + off);
      start_decoding();
      speed = 1;
      jumps++;
      late_before_ = late;
      return;
    }
    speed = 1 + std::clamp(off / RATE, -0.001, 0.001);
    if (++windows_ % 20) return;
    if (late - late_before_ > 4 && wait < MOST_WAIT) wait += RATE / 1000;  // More than 0.1% in ten seconds.
    late_before_ = late;
  }
};
