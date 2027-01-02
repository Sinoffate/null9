#include "small_picture.h"

#include <d3dcompiler.h>

#include <algorithm>
#include <cmath>

#include "encoder.h"

namespace hw_share {

namespace {

using Microsoft::WRL::ComPtr;

// Each pixel is the average of 16 places in the part of the picture that it stands for. With
// one place only, small text would flicker. Each place already takes in the pixels around it, so
// they stand closer together, and at the full size all are the same. Otherwise text would blur.
constexpr char kShaders[] = R"(
Texture2D<float4> picture : register(t0);
SamplerState between_pixels : register(s0);

cbuffer Shown : register(b0) {
  float2 from;
  float part;
  float unused;
};

struct Corner {
  float4 place : SV_Position;
  float2 at : TEXCOORD0;
};

Corner WholePicture(uint corner : SV_VertexID) {
  Corner result;
  float2 at = float2(corner == 1 ? 2 : 0, corner == 2 ? 2 : 0);
  result.at = from + at * part;
  result.place = float4(at.x * 2 - 1, 1 - at.y * 2, 0, 1);
  return result;
}

float4 Shrink(Corner corner) : SV_Target {
  float2 size;
  picture.GetDimensions(size.x, size.y);
  float2 spread = max(float2(ddx(corner.at.x), ddy(corner.at.y)) - 1 / size, 0);
  float3 color = 0;
  [unroll] for (uint i = 0; i < 16; i++) {
    float2 shift = (float2(i % 4, i / 4) - 1.5) / 4;
    color += picture.SampleLevel(between_pixels, corner.at + shift * spread, 0).rgb;
  }
  return float4(color / 16, 1);
}
)";

ComPtr<ID3DBlob> Compile(const char* function, const char* target) {
  ComPtr<ID3DBlob> code;
  ComPtr<ID3DBlob> errors;
  Check(D3DCompile(kShaders, sizeof(kShaders) - 1, nullptr, nullptr, nullptr, function, target,
                   D3DCOMPILE_ENABLE_STRICTNESS | D3DCOMPILE_WARNINGS_ARE_ERRORS, 0, &code,
                   &errors),
        function);
  return code;
}

}  // namespace

SmallPicture::SmallPicture(ID3D11Device* device) : device_(device) {
  device_->GetImmediateContext(&context_);
  const auto vertex = Compile("WholePicture", "vs_4_0");
  Check(device_->CreateVertexShader(vertex->GetBufferPointer(), vertex->GetBufferSize(), nullptr,
                                    &whole_picture_),
        "CreateVertexShader");
  const auto shrink = Compile("Shrink", "ps_4_0");
  Check(device_->CreatePixelShader(shrink->GetBufferPointer(), shrink->GetBufferSize(), nullptr,
                                   &shrink_),
        "Shrink");
  D3D11_SAMPLER_DESC sampler = {};
  sampler.Filter = D3D11_FILTER_MIN_MAG_LINEAR_MIP_POINT;
  sampler.AddressU = sampler.AddressV = sampler.AddressW = D3D11_TEXTURE_ADDRESS_CLAMP;
  sampler.ComparisonFunc = D3D11_COMPARISON_NEVER;
  sampler.MaxLOD = D3D11_FLOAT32_MAX;
  Check(device_->CreateSamplerState(&sampler, &between_pixels_), "CreateSamplerState");
  const CD3D11_BUFFER_DESC shown(16, D3D11_BIND_CONSTANT_BUFFER);
  Check(device_->CreateBuffer(&shown, nullptr, &shown_), "CreateBuffer");
}

void SmallPicture::Resize(int width, int height, int most_width, int most_height) {
  const double scale =
      std::min({static_cast<double>(std::min(most_width, kMostWidth)) / width,
                static_cast<double>(std::min(most_height, kMostHeight)) / height, 1.0});
  const auto fit = [scale](int length) {
    return std::max(1, static_cast<int>(std::lround(length * scale)));
  };
  if (fit(width) == width_ && fit(height) == height_) return;
  width_ = fit(width);
  height_ = fit(height);
  D3D11_TEXTURE2D_DESC about = {};
  about.Width = width_;
  about.Height = height_;
  about.MipLevels = about.ArraySize = about.SampleDesc.Count = 1;
  about.Format = DXGI_FORMAT_R8G8B8A8_UNORM;
  about.BindFlags = D3D11_BIND_RENDER_TARGET;
  Check(device_->CreateTexture2D(&about, nullptr, drawn_.ReleaseAndGetAddressOf()),
        "CreateTexture2D");
  Check(device_->CreateRenderTargetView(drawn_.Get(), nullptr, target_.ReleaseAndGetAddressOf()),
        "CreateRenderTargetView");
  about.Usage = D3D11_USAGE_STAGING;
  about.BindFlags = 0;
  about.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
  Check(device_->CreateTexture2D(&about, nullptr, readable_.ReleaseAndGetAddressOf()),
        "CreateTexture2D");
}

void SmallPicture::Begin(ID3D11ShaderResourceView* picture, int width, int height, int most_width,
                         int most_height, const Part& part) {
  if (is_waiting_) return;
  Resize(width, height, most_width, most_height);
  context_->IASetPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
  const float shown[] = {part.left, part.top, part.size, 0};
  context_->UpdateSubresource(shown_.Get(), 0, nullptr, shown, 0, 0);
  context_->VSSetShader(whole_picture_.Get(), nullptr, 0);
  context_->VSSetConstantBuffers(0, 1, shown_.GetAddressOf());
  context_->PSSetShader(shrink_.Get(), nullptr, 0);
  context_->PSSetSamplers(0, 1, between_pixels_.GetAddressOf());
  context_->PSSetShaderResources(0, 1, &picture);
  context_->OMSetRenderTargets(1, target_.GetAddressOf(), nullptr);
  const D3D11_VIEWPORT whole = {
      0, 0, static_cast<float>(width_), static_cast<float>(height_), 0, 1};
  context_->RSSetViewports(1, &whole);
  context_->Draw(3, 0);
  // Do not hold on to the picture.
  context_->ClearState();
  context_->CopyResource(readable_.Get(), drawn_.Get());
  // Otherwise the card could leave it for later, and Take() would never find it done.
  context_->Flush();
  is_waiting_ = true;
}

bool SmallPicture::Take(
    const std::function<void(const uint8_t* pixels, int stride, int width, int height)>& take) {
  if (!is_waiting_) return false;
  D3D11_MAPPED_SUBRESOURCE pixels = {};
  const HRESULT code =
      context_->Map(readable_.Get(), 0, D3D11_MAP_READ, D3D11_MAP_FLAG_DO_NOT_WAIT, &pixels);
  if (code == DXGI_ERROR_WAS_STILL_DRAWING) return false;
  Check(code, "Map");
  is_waiting_ = false;
  take(static_cast<const uint8_t*>(pixels.pData), static_cast<int>(pixels.RowPitch), width_,
       height_);
  context_->Unmap(readable_.Get(), 0);
  return true;
}

}  // namespace hw_share
