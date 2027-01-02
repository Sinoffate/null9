// What went wrong with the card, for the app's log.
// hw_watch has a failure.h, and flutter_webrtc is built with both folders.
#pragma once

#include <windows.h>

#include <cstdint>

namespace hw_show {

// What was being done. `PictureFault` in the app's card_pictures.dart has the same list.
enum class Step : int32_t {
  kOpening,
  kShaders,
  kPlanes,
  kSharedPicture,
  kDrawing,
  kWaiting,
  kSize,
};

// Thrown when Windows or a driver refuses something. Never leaves this folder.
struct Failure {
  HRESULT code;
  Step step;
};

inline void Check(HRESULT code, Step step) {
  if (FAILED(code)) throw Failure{code, step};
}

// The last one, and how many there were since the app started. From any thread.
struct Failures {
  int32_t count = 0;
  Failure last = {};
};
void Report(const Failure& failure) noexcept;
Failures Reported() noexcept;

}  // namespace hw_show
