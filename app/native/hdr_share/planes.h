#pragma once

#include <cstdint>

namespace hdr_share {

// An ordinary picture, in the form that the video encoder wants (I420, BT.601, limited
// range). flutter_webrtc uses the same for every other share.
struct Planes {
  int width;
  int height;
  const uint8_t* y;
  const uint8_t* u;
  const uint8_t* v;
  int y_stride;
  int u_stride;
  int v_stride;
};

}  // namespace hdr_share
