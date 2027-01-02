// Decodes H.264 on the graphics card, with the decoder that is a part of Windows. It uses the
// driver of the card in this process. So only the program for this may open one.
#pragma once

#include <cstdint>
#include <memory>

#include "h264_filter.h"
#include "shape.h"

namespace hw_watch {

enum class Where {
  kCard,
  // Only for tests on machines without a graphics card.
  kProcessor,
};

// Every function may throw Failure. After that, only the destructor may be called.
class Decoder {
 public:
  virtual ~Decoder() = default;

  // Decodes one frame and hands over its picture, which is only there during the call.
  virtual void Decode(const SafeFrame& frame, const TakePlanes& take) = 0;
};

// Finds a graphics card that decodes H.264.
std::unique_ptr<Decoder> OpenDecoder(Where where);

}  // namespace hw_watch
