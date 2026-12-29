#pragma once

#include <cstdint>

struct ID3D11Device;
struct ID3D11ShaderResourceView;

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

// An ordinary picture that is still on the graphics card, as RGB.
struct OnCard {
  int width;
  int height;
  ID3D11Device* device;
  ID3D11ShaderResourceView* picture;
};

}  // namespace hdr_share
