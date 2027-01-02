// Stands between a camera and everything that shows or sends its picture. Used by the app and
// by tests/blur/library/through.cpp, which looks for clear pictures behind it.

#ifndef CAMERA_BACKGROUND_GUARD_H_
#define CAMERA_BACKGROUND_GUARD_H_

#include <cstddef>
#include <cstdint>
#include <mutex>
#include <vector>

#include "rtc_types.h"
#include "rtc_video_frame.h"
#include "rtc_video_processor.h"
#include "rtc_video_source.h"

namespace camera_background {

// One of the three parts of a picture. See `Part` in rust/effect/src/shared.rs.
struct Part {
  const uint8_t* dots;
  int32_t stride;
};

// `camera_background_picture` in rust/src/lib.rs.
using PictureFunction = int32_t (*)(const void* behind, const Part* parts,
                                    int32_t width, int32_t height, uint8_t* out,
                                    size_t length);

class Guard : public libwebrtc::RTCVideoProcessor {
 public:
  using Frame = libwebrtc::scoped_refptr<libwebrtc::RTCVideoFrame>;
  using Source = libwebrtc::scoped_refptr<libwebrtc::RTCVideoSource>;

  // `behind` comes from the Rust half. It has to outlive this, like the one of a look.
  Guard(PictureFunction picture, const void* behind)
      : picture_(picture), behind_(behind) {}

  // On the thread of the camera, for each of its pictures. Without an answer, nobody gets one.
  Frame Process(Frame frame) override {
    std::lock_guard<std::mutex> lock(mutex_);
    if (look_ != nullptr) {
      Frame seen = Change(look_, frame);
      if (seen.get() != nullptr) look_source_->OnCapturedFrame(seen);
    }
    return Change(behind_, frame);
  }

  // Gives the same camera to `source` too, with something else behind the person. So they can
  // look at it before others do.
  void Look(const void* behind, Source source) {
    std::lock_guard<std::mutex> lock(mutex_);
    look_ = behind;
    look_source_ = source;
  }

  // Once this returns, nothing uses what was given to `Look`.
  void EndLook() {
    std::lock_guard<std::mutex> lock(mutex_);
    look_ = nullptr;
    look_source_ = nullptr;
  }

  // From the next picture on, everyone gets what the look had. Once this returns, nothing uses
  // what was behind the person before.
  void UseLook() {
    std::lock_guard<std::mutex> lock(mutex_);
    if (look_ == nullptr) return;
    behind_ = look_;
    look_ = nullptr;
    look_source_ = nullptr;
  }

 private:
  Frame Change(const void* behind, const Frame& frame) const {
    const int width = frame->width(), height = frame->height();
    if (width <= 0 || height <= 0) return nullptr;
    const int half_width = (width + 1) / 2, half_height = (height + 1) / 2;
    const size_t size = static_cast<size_t>(width) * height;
    const size_t half = static_cast<size_t>(half_width) * half_height;
    std::vector<uint8_t> out(size + 2 * half);
    const Part parts[3] = {{frame->DataY(), frame->StrideY()},
                           {frame->DataU(), frame->StrideU()},
                           {frame->DataV(), frame->StrideV()}};
    switch (picture_(behind, parts, width, height, out.data(), out.size())) {
      case 0:
        return libwebrtc::RTCVideoFrame::Create(
            width, height, out.data(), width, out.data() + size, half_width,
            out.data() + size + half, half_width);
      case 1:  // The person chose to show their room.
        return frame;
      default:
        return nullptr;
    }
  }

  const PictureFunction picture_;
  std::mutex mutex_;
  const void* behind_;
  const void* look_ = nullptr;
  Source look_source_;
};

}  // namespace camera_background

#endif  // CAMERA_BACKGROUND_GUARD_H_
