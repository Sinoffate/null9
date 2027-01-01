// The sound of one track, as loud as it has to be on the second device.
#pragma once

#include <algorithm>
#include <atomic>
#include <cstddef>
#include <cstdint>

#include "sound_sum.h"

namespace second_device {

// WebRTC's own volume does not count here, because the sound is taken before it.
class TrackSound {
 public:
  explicit TrackSound(float volume) : volume_(volume), now_(volume) {}

  // From any thread. 1 changes nothing.
  void SetVolume(float volume) { volume_ = volume; }
  void SwitchOn(bool is_on) { is_on_ = is_on; }

  // Makes two channels of 10 ms from WebRTC. Answers false if there is nothing to play: the
  // track is off, or this has another form than 16 bits at 48 kHz, which Opus always has.
  bool Take(const void* data, int bits, int rate, size_t channels, size_t frames,
            int16_t* out) {
    if (!is_on_ || bits != 16 || rate != 48000 || frames != kPiece || channels == 0)
      return false;
    const auto* in = static_cast<const int16_t*>(data);
    const float wanted = volume_;
    const float step = (wanted - now_) / kPiece;
    for (size_t i = 0; i < kPiece; ++i) {
      const float volume = now_ + step * static_cast<float>(i);
      for (size_t side = 0; side < 2; ++side) {
        const float value = volume * in[i * channels + (std::min)(side, channels - 1)];
        out[2 * i + side] =
            static_cast<int16_t>(std::clamp(value, -32768.f, 32767.f));
      }
    }
    now_ = wanted;
    return true;
  }

 private:
  std::atomic<float> volume_;
  std::atomic<bool> is_on_{true};
  float now_;
};

}  // namespace second_device
