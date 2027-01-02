#ifndef RUNNER_SCREEN_DOT_H_
#define RUNNER_SCREEN_DOT_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>

#include "screen_dot_window.h"

// Lets the app show where a viewer points, on what it shares. The app decides who
// may. The other half is lib/pointing/screen_dot.dart.
class ScreenDot {
 public:
  explicit ScreenDot(flutter::BinaryMessenger* messenger);
  ~ScreenDot();

  ScreenDot(const ScreenDot&) = delete;
  ScreenDot& operator=(const ScreenDot&) = delete;

 private:
  flutter::MethodChannel<flutter::EncodableValue> channel_;
  ScreenDotWindow window_;
};

#endif  // RUNNER_SCREEN_DOT_H_
