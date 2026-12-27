// Turns sound that comes in uneven pieces into an even stream.
#pragma once

#include <atomic>
#include <cstdint>
#include <map>
#include <mutex>
#include <thread>
#include <vector>

#include "share_sound.h"

namespace share_sound {

// What one program plays, on its way out. A computer hands sound over late now and then, so
// some of it waits here. It waits longer after sound came too late.
class Queue {
 public:
  void Push(const int16_t* samples, size_t length);

  // Adds the next 10 ms to `sum`. Adds nothing if there is not enough yet.
  void Pull(int32_t* sum);

  // How many samples of each channel wait here.
  size_t size() const { return (samples_.size() - start_) / kChannels; }

 private:
  void Drop(size_t length);

  std::vector<int16_t> samples_;
  // Where the samples begin that are still needed.
  size_t start_ = 0;
  // How much to have before starting.
  size_t wanted_ = 3 * kPiece;
  bool is_waiting_ = true;
  bool has_run_out_ = false;
  int waits_ = 0;
};

// Adds up what several programs play, and hands it over every 10 ms.
class Mixer {
 public:
  explicit Mixer(Take take);
  ~Mixer();
  Mixer(const Mixer&) = delete;
  Mixer& operator=(const Mixer&) = delete;

  // From any thread. `program` is any number that tells programs apart.
  void Push(uint32_t program, const int16_t* samples, size_t length);
  void Remove(uint32_t program);

 private:
  void Run();

  const Take take_;
  std::mutex mutex_;
  std::map<uint32_t, Queue> queues_;
  std::atomic<bool> is_stopping_{false};
  std::thread thread_;
};

}  // namespace share_sound
