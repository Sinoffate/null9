// Turns an ordinary picture into the form that encoders take, on the graphics card.
#pragma once

#include <d3d11.h>
#include <wrl/client.h>

#include "part.h"

namespace hw_share {

// Every function throws Failure if the graphics card refuses.
class ToNv12 {
 public:
  explicit ToNv12(ID3D11Device* device);

  // Fills `to`, an NV12 texture of `width` x `height`, with `picture`, scaled if it has
  // another size. The colors are BT.601 with limited range, like those that flutter_webrtc
  // sends. With a `part`, only that goes in, enlarged.
  void Convert(ID3D11ShaderResourceView* picture, ID3D11Texture2D* to, int width, int height,
               const Part& part = {});

 private:
  Microsoft::WRL::ComPtr<ID3D11Device> device_;
  Microsoft::WRL::ComPtr<ID3D11DeviceContext> context_;
  Microsoft::WRL::ComPtr<ID3D11VertexShader> whole_picture_;
  Microsoft::WRL::ComPtr<ID3D11PixelShader> to_y_;
  Microsoft::WRL::ComPtr<ID3D11PixelShader> to_uv_;
  Microsoft::WRL::ComPtr<ID3D11SamplerState> between_pixels_;
  Microsoft::WRL::ComPtr<ID3D11Buffer> shown_;
};

}  // namespace hw_share
