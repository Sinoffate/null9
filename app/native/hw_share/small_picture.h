// Makes a small copy of a picture on the graphics card, and brings it to the processor. So the
// person who shares can see what goes out, although the picture itself never leaves the card.
#pragma once

#include <d3d11.h>
#include <wrl/client.h>

#include <cstdint>
#include <functional>

#include "part.h"

namespace hw_share {

// Use it from one thread. Every function throws Failure if the graphics card refuses.
class SmallPicture {
 public:
  static constexpr int kMostWidth = 1920;
  static constexpr int kMostHeight = 1080;

  explicit SmallPicture(ID3D11Device* device);

  // Begins to make a small copy of `picture`, which has this size. It keeps the shape and is at
  // most as large as given, and as the largest above. Does nothing while the one before it was not
  // taken. It never waits for the card. With a `part`, the copy shows only that, in the same size.
  void Begin(ID3D11ShaderResourceView* picture, int width, int height, int most_width,
             int most_height, const Part& part = {});

  // Gives the copy to `take`, if the card is done with it: red, green, blue and 255 for each
  // pixel, only there until `take` returns. False if there is none yet.
  bool Take(const std::function<void(const uint8_t* pixels, int stride, int width, int height)>&
                take);

 private:
  void Resize(int width, int height, int most_width, int most_height);

  Microsoft::WRL::ComPtr<ID3D11Device> device_;
  Microsoft::WRL::ComPtr<ID3D11DeviceContext> context_;
  Microsoft::WRL::ComPtr<ID3D11VertexShader> whole_picture_;
  Microsoft::WRL::ComPtr<ID3D11PixelShader> shrink_;
  Microsoft::WRL::ComPtr<ID3D11SamplerState> between_pixels_;
  Microsoft::WRL::ComPtr<ID3D11Buffer> shown_;

  int width_ = 0;
  int height_ = 0;
  bool is_waiting_ = false;
  Microsoft::WRL::ComPtr<ID3D11Texture2D> drawn_;
  Microsoft::WRL::ComPtr<ID3D11RenderTargetView> target_;
  Microsoft::WRL::ComPtr<ID3D11Texture2D> readable_;
};

}  // namespace hw_share
