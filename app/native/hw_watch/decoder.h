// Decodes H.264 on the graphics card, with the decoder that is a part of Windows. It uses the
// driver of the card in this process. So only the program for this may open one.
#pragma once

#include <cstdint>
#include <functional>
#include <memory>

#include "h264_filter.h"

namespace hw_watch {

enum class Where {
  kCard,
  // Only for tests on machines without a graphics card.
  kProcessor,
};

// All of the picture that the decoder made, as NV12. Shape says which part of it to show.
struct Planes {
  const uint8_t* y;
  const uint8_t* uv;
  int stride;
};

// Every function may throw Failure. After that, only the destructor may be called.
class Decoder {
 public:
  virtual ~Decoder() = default;

  // Decodes one frame and hands over its picture, which is only there during the call.
  virtual void Decode(const SafeFrame& frame,
                      const std::function<void(const Planes& planes)>& take) = 0;
};

// Finds a graphics card that decodes H.264.
std::unique_ptr<Decoder> OpenDecoder(Where where);

}  // namespace hw_watch
