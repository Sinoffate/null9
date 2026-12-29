// Turns an HDR picture into the ordinary picture that a share sends.
#pragma once

#include <d3d11.h>
#include <wrl/client.h>

#include <functional>

#include "planes.h"

namespace hdr_share {

// How bright the screen is, in nits.
struct Brightness {
  // What Windows shows ordinary white at. The person sets it with "SDR content brightness".
  float white;
  // The brightest that the screen can show.
  float peak;
};

// Works on the graphics card. Every function throws winrt::hresult_error if that fails.
class ToSdr {
 public:
  explicit ToSdr(ID3D11Device* device);

  // `picture` is linear light in Windows' own form for HDR (scRGB, half floats), where 1
  // is 80 nits. Uses its top left `width` x `height` pixels. The planes that `take` gets
  // are only there until it returns.
  void Convert(ID3D11Texture2D* picture, int width, int height, Brightness brightness,
               const std::function<void(const Planes&)>& take);

  // The same in two steps, for those who don't need the picture off the graphics card. What
  // Draw() gives stays until the next one.
  OnCard Draw(ID3D11Texture2D* picture, int width, int height, Brightness brightness);
  void Read(const std::function<void(const Planes&)>& take);

 private:
  // A picture that is drawn on the graphics card and can then be read here.
  struct Target {
    Microsoft::WRL::ComPtr<ID3D11Texture2D> texture;
    Microsoft::WRL::ComPtr<ID3D11RenderTargetView> view;
    Microsoft::WRL::ComPtr<ID3D11Texture2D> readable;
  };

  Target MakeTarget(int width, int height);
  void Resize(int width, int height);
  void Prepare();
  void Fill(ID3D11PixelShader* shader, ID3D11ShaderResourceView* from, int width, int height,
            ID3D11RenderTargetView* const* to, int count);

  Microsoft::WRL::ComPtr<ID3D11Device> device_;
  Microsoft::WRL::ComPtr<ID3D11DeviceContext> context_;
  Microsoft::WRL::ComPtr<ID3D11VertexShader> whole_picture_;
  Microsoft::WRL::ComPtr<ID3D11PixelShader> to_sdr_;
  Microsoft::WRL::ComPtr<ID3D11PixelShader> to_y_;
  Microsoft::WRL::ComPtr<ID3D11PixelShader> to_uv_;
  Microsoft::WRL::ComPtr<ID3D11Buffer> settings_;
  Microsoft::WRL::ComPtr<ID3D11SamplerState> between_pixels_;

  int width_ = 0;
  int height_ = 0;
  Microsoft::WRL::ComPtr<ID3D11Texture2D> sdr_;
  Microsoft::WRL::ComPtr<ID3D11RenderTargetView> sdr_target_;
  Microsoft::WRL::ComPtr<ID3D11ShaderResourceView> sdr_view_;
  Target y_;
  Target u_;
  Target v_;
};

}  // namespace hdr_share
