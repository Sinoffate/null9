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

// Follows a count that grows in uneven steps, such as the frames that a device took. Gives
// the even line through them. That matters because both sides come in bursts, and the way the
// bursts of two devices meet changes over minutes. The bare difference would swing with it.
class Pace {
 public:
  void Update(double now, double count) {
    if (begin_ < 0) {
      begin_ = last_ = now;
      line_ = count;
      return;
    }
    const double passed = now - last_;
    last_ = now;
    line_ += rate_ * passed;
    const double off = count - line_;
    // Learns fast at first, and slowly once it knows the clock.
    const double turn = std::clamp(3 / (now - begin_ + 0.1), 0.1, 1.0);
    line_ += off * std::min(1.0, 1.414 * turn * passed);
    rate_ += off * std::min(1.0, turn * turn * passed);
  }
  // How far the line is ahead of a count at a moment.
  double Ahead(double now, double count) const {
    return line_ + rate_ * (now - last_) - count;
  }
  double rate() const { return rate_; }
  double since_last(double now) const { return begin_ < 0 ? 0 : now - last_; }
  double known_for(double now) const { return begin_ < 0 ? 0 : now - begin_; }

 private:
  double begin_ = -1, last_ = 0, line_ = 0, rate_ = 48000;
};

class SecondPlayer {
 public:
  // Holds about this much sound.
  explicit SecondPlayer(double target_ms) : target_(target_ms * 48) {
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

  // Two channels at 48 kHz, in turns. `now` is in seconds of any clock that never jumps.
  void Push(const int16_t* samples, size_t frames, double now) {
    std::lock_guard<std::mutex> lock(mutex_);
    ForgetAfterPause(in_, pushed_, now);
    sound_.insert(sound_.end(), samples, samples + frames * 2);
    pushed_ += static_cast<double>(frames);
    in_.Update(now, pushed_);
    if (Held() > target_ + kMost) {
      // After a stall. Better one jump than being late from then on.
      at_ += Held() - target_;
      ++jumps_;
    }
    DropOld();
  }

  void Pull(int16_t* out, size_t frames, double now) {
    std::lock_guard<std::mutex> lock(mutex_);
    ForgetAfterPause(out_, pulled_, now);
    pulled_ += static_cast<double>(frames);
    out_.Update(now, pulled_);
    if (!is_playing_ && Held() < target_) {
      std::fill_n(out, frames * 2, int16_t{0});
      return;
    }
    is_playing_ = true;
    Follow(now);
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

  // No stream played for a while, or the device stopped, as when a laptop sleeps. The count
  // says nothing about the clock then.
  void ForgetAfterPause(Pace& pace, double& count, double now) {
    if (pace.since_last(now) < 0.5)
      return;
    pace = Pace();
    count = 0;
    kept_ = 0;
    speed_ = 1;
  }

  void Follow(double now) {
    // Before that, the clocks are only guesses.
    if (in_.known_for(now) < 3 || out_.known_for(now) < 3)
      return;
    const double held =
        Held() + in_.Ahead(now, pushed_) - out_.Ahead(now, pulled_);
    // Any amount near the target is as good, and moving to it would change the delay, which
    // the echo removal has to follow.
    if (kept_ == 0)
      kept_ = std::clamp(held, target_ - 5 * 48, target_ + 20 * 48);
    const double wanted = in_.rate() / out_.rate() + 0.01 * (held - kept_) / 48000;
    speed_ = std::clamp(wanted, 1 - kMostSpeed, 1 + kMostSpeed);
  }

  void DropOld() {
    const size_t old = static_cast<size_t>(at_);
    if (old < 4800)
      return;
    sound_.erase(sound_.begin(), sound_.begin() + static_cast<ptrdiff_t>(old * 2));
    at_ -= static_cast<double>(old);
  }

  const double target_;
  std::array<std::array<float, kTaps>, kSteps + 1> table_{};
  std::mutex mutex_;
  std::vector<int16_t> sound_;
  Pace in_, out_;
  double pushed_ = 0, pulled_ = 0, kept_ = 0;
  double at_ = 0, speed_ = 1;
  bool is_playing_ = false;
  int gaps_ = 0, jumps_ = 0;
};

}  // namespace second_device
