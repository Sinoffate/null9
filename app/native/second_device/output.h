// Plays on one speaker of this computer. linux.cc and windows.cc have it.
#pragma once

#include <cstddef>
#include <cstdint>
#include <functional>
#include <string>

namespace second_device {

class Output {
 public:
  virtual ~Output() = default;

  // Waits until the speaker wants more, then asks `fill` for it, two channels at 48 kHz in
  // turns. Answers false if the speaker is gone.
  virtual bool Play(const std::function<void(int16_t* out, size_t frames)>& fill) = 0;

  // How long what is played now takes until it is heard, as far as the system knows.
  virtual double LateMs() = 0;
};

// Opens the speaker that WebRTC's list calls `id`, or answers null. Use it only on the thread
// that called this.
Output* Open(const std::string& id);

}  // namespace second_device
