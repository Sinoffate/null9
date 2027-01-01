// Plays some sounds of a call on another speaker than the rest.
//
// WebRTC plays on one speaker only. This takes the sound of single tracks from it and plays
// that on a second one. Whoever uses this also has to tell the echo removal, as
// ../webrtc/other_device.patch explains.
#pragma once

#include <atomic>
#include <cstdint>
#include <memory>
#include <mutex>
#include <string>

#include "second_player.h"
#include "sound_sum.h"

namespace second_device {

// Dart has the same list.
enum class Status : int32_t {
  kOff = 0,
  kOpening = 1,
  kPlaying = 2,
  // There is no such speaker, it is gone, or the system takes no sound for it.
  kFailed = 3,
};

struct State {
  Status status;
  // How long a sound takes until it is heard. 0 while that is not known.
  double late_ms;
  int gaps;
};

// Notices that the system takes no more sound, without an error.
class Standstill {
 public:
  // True if `taken` has not changed for 5 seconds. `now` is in seconds. The time counts from
  // the look that first saw it, so a computer that slept between two looks is no standstill.
  bool Look(double now, double taken) {
    if (taken != taken_ || since_ < 0) {
      taken_ = taken;
      since_ = now;
    }
    return now - since_ > 5;
  }

 private:
  double since_ = -1, taken_ = 0;
};

class SecondDevice {
 public:
  SecondDevice();
  ~SecondDevice();
  SecondDevice(const SecondDevice&) = delete;
  SecondDevice& operator=(const SecondDevice&) = delete;

  // Plays on the speaker that WebRTC's list calls `id` from now on, or nowhere if that is
  // empty. Returns at once, before the speaker is open.
  void Use(const std::string& id);

  // Adds 10 ms of one source, two channels at 48 kHz in turns. Always from the same thread.
  void Add(uint64_t source, const int16_t* piece);

  State state();

 private:
  // What the thread that plays shares with this. The thread keeps it alive, because it can
  // take a while to end.
  struct Playing {
    SecondPlayer player{40};
    std::atomic<bool> is_stopped{false};
    std::atomic<Status> status{Status::kOpening};
    std::atomic<double> late_ms{0};
    // How many frames the system took so far.
    std::atomic<double> taken{0};
    // Only under `mutex_`.
    Standstill standstill;
  };

  static void Run(const std::shared_ptr<Playing>& playing, const std::string& id);

  void Take(const int16_t* piece);

  std::mutex mutex_;
  std::shared_ptr<Playing> playing_;
  SoundSum sum_;
};

}  // namespace second_device
