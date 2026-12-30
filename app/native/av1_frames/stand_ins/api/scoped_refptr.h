// Stands in for WebRTC's file of this name in av1_steps_test.cc.
#pragma once

#include <memory>

namespace webrtc {

// Counts nothing: the test keeps everything on its stack.
template <class T>
class scoped_refptr {
 public:
  scoped_refptr(T* thing = nullptr) : thing_(thing) {}
  T* operator->() const { return thing_; }
  explicit operator bool() const { return thing_; }

 private:
  T* thing_;
};

}  // namespace webrtc
