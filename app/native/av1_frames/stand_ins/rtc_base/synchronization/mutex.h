// Stands in for WebRTC's file of this name in av1_steps_test.cc.
#pragma once

#include <mutex>

namespace webrtc {

using Mutex = std::mutex;

class MutexLock {
 public:
  explicit MutexLock(Mutex* mutex) : lock_(*mutex) {}

 private:
  std::lock_guard<std::mutex> lock_;
};

}  // namespace webrtc
