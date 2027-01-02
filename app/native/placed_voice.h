// Changes a voice so that it comes from one side in headphones.
//
// Each ear gets the voice as it would arrive around a round head: the far one up to 0.66 ms
// later, and with fewer high tones. This is the model of Brown and Duda, "A structural model
// for binaural sound synthesis" (1998). docs/positional-voice.md has the measurements.
#pragma once

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstddef>
#include <cstdint>

namespace null9 {

class PlacedVoice {
 public:
  // From -90, which is the left ear, to 90. Counts from the next piece of sound. On any
  // thread.
  void Place(float degrees) {
    wanted_ = (std::max)(-90.f, (std::min)(90.f, degrees));
  }

  // Leaves the voice as it is.
  void Stop() { wanted_ = kNowhere; }

  // Changes a piece of two channels right where it is. Always call it on one thread.
  void Change(int16_t* sound, size_t frames, int rate) {
    if (rate < 8000 || rate > 48000 || frames == 0)
      return;
    const float wanted = wanted_;
    if (IsSilent(sound, 2 * frames)) {
      // The media library gives every track that is silent the same memory, so writing here
      // would put a noise into other voices.
      Forget();
      place_ = wanted;
      return;
    }
    if (place_ == kNowhere && wanted == kNowhere)
      return;
    if (rate != rate_) {
      rate_ = rate;
      Forget();
      Turn(place_);
    }
    const bool is_moving = wanted != place_;
    const bool was_placed = place_ != kNowhere;
    const Ear old_left = left_, old_right = right_;
    if (is_moving) {
      place_ = wanted;
      Turn(wanted);
    }
    Ear from_left = old_left, from_right = old_right;
    for (size_t i = 0; i < frames; i++) {
      const float own_left = sound[2 * i], own_right = sound[2 * i + 1];
      past_[at_ % kPast] = (own_left + own_right) / 2;
      float left = own_left, right = own_right;
      if (wanted != kNowhere) {
        left = Hear(left_);
        right = Hear(right_);
      }
      if (is_moving) {
        // A jump would click.
        const float share = static_cast<float>(i + 1) / frames;
        left = left * share +
               (was_placed ? Hear(from_left) : own_left) * (1 - share);
        right = right * share +
                (was_placed ? Hear(from_right) : own_right) * (1 - share);
      }
      at_++;
      sound[2 * i] = Whole(left);
      sound[2 * i + 1] = Whole(right);
    }
  }

 private:
  static constexpr float kNowhere = 1000;
  // More than the longest way around the head, in samples.
  static constexpr unsigned kPast = 64;

  struct Ear {
    unsigned wait = 0;
    float part = 0;
    float b0 = 1, b1 = 0, a1 = 0;
    float in = 0, out = 0;
  };

  static bool IsSilent(const int16_t* sound, size_t length) {
    return std::all_of(sound, sound + length, [](int16_t x) { return x == 0; });
  }

  static int16_t Whole(float x) {
    return static_cast<int16_t>(
        std::lrint((std::max)(-32768.f, (std::min)(32767.f, x))));
  }

  void Forget() {
    std::fill(past_, past_ + kPast, 0.f);
    left_.in = left_.out = right_.in = right_.out = 0;
  }

  void Turn(float degrees) {
    if (degrees == kNowhere)
      return;
    Turn(left_, std::fabs(degrees + 90));
    Turn(right_, std::fabs(degrees - 90));
  }

  // The voice comes from `degrees` away from where this ear points, from 0 to 180.
  void Turn(Ear& ear, double degrees) const {
    const double pi = 3.14159265358979323846;
    const double radius = 0.0875, speed = 343;
    const double angle = degrees * pi / 180;
    const double way =
        angle < pi / 2 ? 1 - std::cos(angle) : 1 + angle - pi / 2;
    const double wait = way * radius / speed * rate_;
    ear.wait = static_cast<unsigned>(wait);
    ear.part = static_cast<float>(wait - ear.wait);
    // High tones are strongest near the ear, and weakest a little before the far side.
    const double high = 1.05 + 0.95 * std::cos(angle * 180 / 150);
    const double w = 2 * speed / radius, k = 2.0 * rate_;
    ear.b0 = static_cast<float>((w + high * k) / (w + k));
    ear.b1 = static_cast<float>((w - high * k) / (w + k));
    ear.a1 = static_cast<float>((w - k) / (w + k));
  }

  float Hear(Ear& ear) const {
    const float in = past_[(at_ - ear.wait) % kPast] * (1 - ear.part) +
                     past_[(at_ - ear.wait - 1) % kPast] * ear.part;
    ear.out = ear.b0 * in + ear.b1 * ear.in - ear.a1 * ear.out;
    ear.in = in;
    return ear.out;
  }

  std::atomic<float> wanted_{kNowhere};
  float place_ = kNowhere;
  int rate_ = 0;
  float past_[kPast] = {};
  unsigned at_ = 0;
  Ear left_, right_;
};

}  // namespace null9
