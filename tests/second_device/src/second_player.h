// Keeps the sound for the second device in step with that device's own clock.
//
// WebRTC hands over 10 ms whenever the first device asks for more. The second device asks at
// its own pace, which is never quite the same. So this holds a little sound in between, and
// plays it a tiny bit faster or slower to keep that amount steady.
#pragma once

#include <algorithm>
#include <array>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <mutex>
#include <vector>

namespace second_device {

class SecondPlayer {
 public:
  // With follows false, it plays at one speed, to show what happens then.
  explicit SecondPlayer(double target_ms, bool follows = true)
      : target_(target_ms * 48), follows_(follows) {
    for (int step = 0; step <= kSteps; ++step) {
      double sum = 0;
      for (int tap = 0; tap < kTaps; ++tap) {
        const double x = tap - kTaps / 2 + 1 - static_cast<double>(step) / kSteps;
        const double sinc = x == 0 ? 1 : std::sin(kPi * x) / (kPi * x);
        const double window = std::pow(std::cos(kPi * x / (kTaps + 1)), 2);
        table_[step][tap] = static_cast<float>(sinc * window);
        sum += sinc * window;
      }
      for (float& value : table_[step])
        value /= static_cast<float>(sum);
    }
  }

  // Two channels at 48 kHz, in turns.
  void Push(const int16_t* samples, size_t frames) {
    std::lock_guard<std::mutex> lock(mutex_);
    sound_.insert(sound_.end(), samples, samples + frames * 2);
    if (Held() > target_ + kMost) {
      // After a stall. Better one jump than being late from then on.
      at_ += Held() - target_;
      ++jumps_;
      average_ = target_;
    }
    DropOld();
  }

  void Pull(int16_t* out, size_t frames) {
    std::lock_guard<std::mutex> lock(mutex_);
    if (!is_playing_ && Held() < target_) {
      std::fill_n(out, frames * 2, int16_t{0});
      return;
    }
    if (!is_playing_) {
      is_playing_ = true;
      average_ = Held();
    }
    if (follows_)
      Follow(static_cast<double>(frames) / 48000);
    for (size_t i = 0; i < frames; ++i) {
      if (Held() < 1) {
        // Ran empty. Wait until there is enough again.
        std::fill(out + 2 * i, out + 2 * frames, int16_t{0});
        is_playing_ = false;
        ++gaps_;
        return;
      }
      const size_t first = static_cast<size_t>(at_);
      const double place = (at_ - first) * kSteps;
      const int step = static_cast<int>(place);
      const float part = static_cast<float>(place - step);
      float sum[2] = {};
      for (int tap = 0; tap < kTaps; ++tap) {
        const float weight =
            table_[step][tap] + part * (table_[step + 1][tap] - table_[step][tap]);
        sum[0] += weight * sound_[2 * (first + tap)];
        sum[1] += weight * sound_[2 * (first + tap) + 1];
      }
      for (int c = 0; c < 2; ++c)
        out[2 * i + c] = static_cast<int16_t>(
            std::lround(std::clamp(sum[c], -32768.f, 32767.f)));
      at_ += speed_;
    }
  }

  struct State {
    double held_ms, speed;
    int gaps, jumps;
  };
  State state() {
    std::lock_guard<std::mutex> lock(mutex_);
    return {Held() / 48, speed_, gaps_, jumps_};
  }

 private:
  static constexpr double kPi = 3.14159265358979323846;
  static constexpr int kTaps = 32;
  static constexpr int kSteps = 256;
  static constexpr double kMost = 100 * 48;
  // No one hears a change of pitch this small.
  static constexpr double kMostSpeed = 0.002;

  // Frames that can still be played.
  double Held() const {
    return static_cast<double>(sound_.size() / 2) - kTaps - at_;
  }

  void Follow(double seconds) {
    // The amount jumps by 10 ms at each push, so look at its average.
    average_ += (Held() - average_) * std::min(1.0, seconds / 1.0);
    const double late = (average_ - target_) / 48000;
    drift_ = std::clamp(drift_ + 0.002 * late * seconds, -kMostSpeed, kMostSpeed);
    speed_ = 1 + std::clamp(0.05 * late + drift_, -kMostSpeed, kMostSpeed);
  }

  void DropOld() {
    const size_t old = static_cast<size_t>(at_);
    if (old < 4800)
      return;
    sound_.erase(sound_.begin(), sound_.begin() + static_cast<ptrdiff_t>(old * 2));
    at_ -= static_cast<double>(old);
  }

  const double target_;
  const bool follows_;
  std::array<std::array<float, kTaps>, kSteps + 1> table_{};
  std::mutex mutex_;
  std::vector<int16_t> sound_;
  double at_ = 0, average_ = 0, drift_ = 0, speed_ = 1;
  bool is_playing_ = false;
  int gaps_ = 0, jumps_ = 0;
};

}  // namespace second_device
