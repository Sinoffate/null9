// Decodes AV1 on the graphics card, without Windows' decoder in between, which comes from
// Microsoft's store. It uses the driver of the card in this process. So only the program for this
// may open one.
#pragma once

#include <memory>

#include "av1_filter.h"

namespace hw_watch::av1 {

// Every function may throw Failure. After that, only the destructor may be called.
class Decoder {
 public:
  virtual ~Decoder() = default;

  // Decodes one frame of the filter and hands over its picture, which is only there during the
  // call. Every frame that the filter gave has to come, in the same order.
  virtual void Decode(const SafeFrame& frame, const TakePlanes& take) = 0;
};

// Finds a graphics card that decodes AV1.
std::unique_ptr<Decoder> OpenDecoder();

}  // namespace hw_watch::av1
