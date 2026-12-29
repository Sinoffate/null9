#include "to_sdr.h"

#include <d3dcompiler.h>
#include <winrt/base.h>

#include <algorithm>
#include <cstring>

namespace hdr_share {

namespace {

using Microsoft::WRL::ComPtr;
using winrt::check_hresult;

constexpr char kShaders[] = R"(
Texture2D<float4> picture : register(t0);
SamplerState between_pixels : register(s0);

cbuffer Settings : register(b0) {
  // Makes ordinary white 1.
  float to_white;
  // The brightest that the screen can show, where ordinary white is 1.
  float peak;
  float2 pixel;
};

// Everything darker than this stays exactly as it is on the screen. What is brighter gets
// closer together, so that details in lights and skies do not all turn into the same
// white. Ordinary white is above it, and becomes 241 of 255 on a typical screen.
static const float kKnee = 0.75;

float4 WholePicture(uint corner : SV_VertexID) : SV_Position {
  return float4(corner == 1 ? 3 : -1, corner == 2 ? -3 : 1, 0, 1);
}

float4 ToSdr(float4 place : SV_Position) : SV_Target {
  // The limits also remove infinity and what is not a number.
  float3 color = min(max(picture.Load(int3(place.xy, 0)).rgb, -10000), 10000) * to_white;

  // An HDR screen has colors that an ordinary one lacks. They have a part below zero here.
  // Mix in as much gray as it takes, and keep the brightness.
  float light = max(dot(color, float3(0.2126, 0.7152, 0.0722)), 0);
  float lowest = min(color.r, min(color.g, color.b));
  if (lowest < 0) {
    color = light + (color - light) * (light / (light - lowest));
  }

  // All three parts get the same factor, so that the color stays the same.
  float highest = max(color.r, max(color.g, color.b));
  if (peak > 1 && highest > kKnee) {
    float above = highest - kKnee;
    float bend = 1 / (1 - kKnee) - 1 / (peak - kKnee);
    color *= (kKnee + above / (1 + bend * above)) / highest;
  }

  color = saturate(color);
  color = color <= 0.0031308 ? color * 12.92 : 1.055 * pow(color, 1 / 2.4) - 0.055;
  return float4(color, 1);
}

float ToY(float4 place : SV_Position) : SV_Target {
  float3 color = picture.Load(int3(place.xy, 0)).rgb;
  return (16 + dot(color, float3(65.481, 128.553, 24.966))) / 255;
}

struct Uv {
  float u : SV_Target0;
  float v : SV_Target1;
};

Uv ToUv(float4 place : SV_Position) {
  // The middle of four pixels, so this is their average.
  float2 middle = floor(place.xy) * 2 + 1;
  float3 color = picture.SampleLevel(between_pixels, middle * pixel, 0).rgb;
  Uv result;
  result.u = (128 + dot(color, float3(-37.797, -74.203, 112))) / 255;
  result.v = (128 + dot(color, float3(112, -93.786, -18.214))) / 255;
  return result;
}
)";

struct Settings {
  float to_white;
  float peak;
  float pixel_width;
  float pixel_height;
};

ComPtr<ID3DBlob> Compile(const char* function, const char* target) {
  ComPtr<ID3DBlob> code;
  ComPtr<ID3DBlob> errors;
  check_hresult(D3DCompile(kShaders, sizeof(kShaders) - 1, nullptr, nullptr, nullptr, function,
                           target, D3DCOMPILE_ENABLE_STRICTNESS | D3DCOMPILE_WARNINGS_ARE_ERRORS,
                           0, &code, &errors));
  return code;
}

// Lets go of the picture also when `take` throws.
class Mapped {
 public:
  Mapped(ID3D11DeviceContext* context, ID3D11Texture2D* texture)
      : context_(context), texture_(texture) {
    check_hresult(context->Map(texture, 0, D3D11_MAP_READ, 0, &data_));
  }
  ~Mapped() { context_->Unmap(texture_, 0); }
  Mapped(const Mapped&) = delete;
  Mapped& operator=(const Mapped&) = delete;

  const uint8_t* bytes() const { return static_cast<const uint8_t*>(data_.pData); }
  int stride() const { return static_cast<int>(data_.RowPitch); }

 private:
  ID3D11DeviceContext* context_;
  ID3D11Texture2D* texture_;
  D3D11_MAPPED_SUBRESOURCE data_ = {};
};

}  // namespace

ToSdr::ToSdr(ID3D11Device* device) : device_(device) {
  device_->GetImmediateContext(&context_);

  const auto vertex = Compile("WholePicture", "vs_4_0");
  check_hresult(device_->CreateVertexShader(vertex->GetBufferPointer(), vertex->GetBufferSize(),
                                            nullptr, &whole_picture_));
  const auto make = [this](const char* function, ComPtr<ID3D11PixelShader>& shader) {
    const auto code = Compile(function, "ps_4_0");
    check_hresult(device_->CreatePixelShader(code->GetBufferPointer(), code->GetBufferSize(),
                                             nullptr, &shader));
  };
  make("ToSdr", to_sdr_);
  make("ToY", to_y_);
  make("ToUv", to_uv_);

  const CD3D11_BUFFER_DESC settings(sizeof(Settings), D3D11_BIND_CONSTANT_BUFFER);
  check_hresult(device_->CreateBuffer(&settings, nullptr, &settings_));

  CD3D11_SAMPLER_DESC sampler{CD3D11_DEFAULT()};
  sampler.Filter = D3D11_FILTER_MIN_MAG_LINEAR_MIP_POINT;
  check_hresult(device_->CreateSamplerState(&sampler, &between_pixels_));
}

ToSdr::Target ToSdr::MakeTarget(int width, int height) {
  Target target;
  CD3D11_TEXTURE2D_DESC wanted(DXGI_FORMAT_R8_UNORM, width, height, 1, 1,
                               D3D11_BIND_RENDER_TARGET);
  check_hresult(device_->CreateTexture2D(&wanted, nullptr, &target.texture));
  check_hresult(device_->CreateRenderTargetView(target.texture.Get(), nullptr, &target.view));
  wanted.BindFlags = 0;
  wanted.Usage = D3D11_USAGE_STAGING;
  wanted.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
  check_hresult(device_->CreateTexture2D(&wanted, nullptr, &target.readable));
  return target;
}

void ToSdr::Resize(int width, int height) {
  if (width == width_ && height == height_) return;
  width_ = 0;
  const CD3D11_TEXTURE2D_DESC wanted(DXGI_FORMAT_R8G8B8A8_UNORM, width, height, 1, 1,
                                     D3D11_BIND_RENDER_TARGET | D3D11_BIND_SHADER_RESOURCE);
  check_hresult(device_->CreateTexture2D(&wanted, nullptr, sdr_.ReleaseAndGetAddressOf()));
  check_hresult(device_->CreateRenderTargetView(sdr_.Get(), nullptr,
                                                sdr_target_.ReleaseAndGetAddressOf()));
  check_hresult(device_->CreateShaderResourceView(sdr_.Get(), nullptr,
                                                  sdr_view_.ReleaseAndGetAddressOf()));
  y_ = MakeTarget(width, height);
  u_ = MakeTarget((width + 1) / 2, (height + 1) / 2);
  v_ = MakeTarget((width + 1) / 2, (height + 1) / 2);
  width_ = width;
  height_ = height;
}

void ToSdr::Fill(ID3D11PixelShader* shader, ID3D11ShaderResourceView* from, int width, int height,
                 ID3D11RenderTargetView* const* to, int count) {
  // The picture that was drawn last is read next, and can't be both at once.
  ID3D11ShaderResourceView* const nothing = nullptr;
  context_->PSSetShaderResources(0, 1, &nothing);
  context_->OMSetRenderTargets(count, to, nullptr);
  const CD3D11_VIEWPORT whole(0.0f, 0.0f, static_cast<float>(width), static_cast<float>(height));
  context_->RSSetViewports(1, &whole);
  context_->PSSetShader(shader, nullptr, 0);
  context_->PSSetShaderResources(0, 1, &from);
  context_->Draw(3, 0);
}

void ToSdr::Prepare() {
  context_->IASetPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
  context_->VSSetShader(whole_picture_.Get(), nullptr, 0);
  context_->PSSetConstantBuffers(0, 1, settings_.GetAddressOf());
  context_->PSSetSamplers(0, 1, between_pixels_.GetAddressOf());
}

void ToSdr::Convert(ID3D11Texture2D* picture, int width, int height, Brightness brightness,
                    const std::function<void(const Planes&)>& take) {
  Draw(picture, width, height, brightness);
  Read(take);
}

OnCard ToSdr::Draw(ID3D11Texture2D* picture, int width, int height, Brightness brightness) {
  Resize(width, height);

  const Settings settings = {80.0f / brightness.white, brightness.peak / brightness.white,
                             1.0f / static_cast<float>(width), 1.0f / static_cast<float>(height)};
  context_->UpdateSubresource(settings_.Get(), 0, nullptr, &settings, 0, 0);
  ComPtr<ID3D11ShaderResourceView> hdr;
  check_hresult(device_->CreateShaderResourceView(picture, nullptr, &hdr));
  Prepare();
  Fill(to_sdr_.Get(), hdr.Get(), width, height, sdr_target_.GetAddressOf(), 1);
  // Do not hold on to the captured picture. Windows needs it for the next one.
  context_->ClearState();
  return {width, height, device_.Get(), sdr_view_.Get()};
}

void ToSdr::Read(const std::function<void(const Planes&)>& take) {
  Prepare();
  Fill(to_y_.Get(), sdr_view_.Get(), width_, height_, y_.view.GetAddressOf(), 1);
  ID3D11RenderTargetView* const uv[] = {u_.view.Get(), v_.view.Get()};
  Fill(to_uv_.Get(), sdr_view_.Get(), (width_ + 1) / 2, (height_ + 1) / 2, uv, 2);
  context_->ClearState();

  for (const Target* target : {&y_, &u_, &v_}) {
    context_->CopyResource(target->readable.Get(), target->texture.Get());
  }
  const Mapped y(context_.Get(), y_.readable.Get());
  const Mapped u(context_.Get(), u_.readable.Get());
  const Mapped v(context_.Get(), v_.readable.Get());
  take({width_, height_, y.bytes(), u.bytes(), v.bytes(), y.stride(), u.stride(), v.stride()});
}

}  // namespace hdr_share
