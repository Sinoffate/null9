#include "to_nv12.h"

#include <d3dcompiler.h>

#include "encoder.h"

namespace hw_share {

namespace {

using Microsoft::WRL::ComPtr;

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

float ToY(Corner corner) : SV_Target {
  float3 color = picture.Sample(between_pixels, corner.at).rgb;
  return (16 + dot(color, float3(65.481, 128.553, 24.966))) / 255;
}

// The middle of four pixels, so this is their average.
float2 ToUv(Corner corner) : SV_Target {
  float3 color = picture.Sample(between_pixels, corner.at).rgb;
  return float2(128 + dot(color, float3(-37.797, -74.203, 112)),
                128 + dot(color, float3(112, -93.786, -18.214))) / 255;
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

ToNv12::ToNv12(ID3D11Device* device) : device_(device) {
  device_->GetImmediateContext(&context_);
  const auto vertex = Compile("WholePicture", "vs_4_0");
  Check(device_->CreateVertexShader(vertex->GetBufferPointer(), vertex->GetBufferSize(), nullptr,
                                    &whole_picture_),
        "CreateVertexShader");
  const auto y = Compile("ToY", "ps_4_0");
  Check(device_->CreatePixelShader(y->GetBufferPointer(), y->GetBufferSize(), nullptr, &to_y_),
        "ToY");
  const auto uv = Compile("ToUv", "ps_4_0");
  Check(device_->CreatePixelShader(uv->GetBufferPointer(), uv->GetBufferSize(), nullptr, &to_uv_),
        "ToUv");
  D3D11_SAMPLER_DESC sampler = {};
  sampler.Filter = D3D11_FILTER_MIN_MAG_LINEAR_MIP_POINT;
  sampler.AddressU = sampler.AddressV = sampler.AddressW = D3D11_TEXTURE_ADDRESS_CLAMP;
  sampler.ComparisonFunc = D3D11_COMPARISON_NEVER;
  sampler.MaxLOD = D3D11_FLOAT32_MAX;
  Check(device_->CreateSamplerState(&sampler, &between_pixels_), "CreateSamplerState");
  const CD3D11_BUFFER_DESC shown(16, D3D11_BIND_CONSTANT_BUFFER);
  Check(device_->CreateBuffer(&shown, nullptr, &shown_), "CreateBuffer");
}

void ToNv12::Convert(ID3D11ShaderResourceView* picture, ID3D11Texture2D* to, int width,
                     int height, const Part& part) {
  context_->IASetPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
  const float shown[] = {part.left, part.top, part.size, 0};
  context_->UpdateSubresource(shown_.Get(), 0, nullptr, shown, 0, 0);
  context_->VSSetShader(whole_picture_.Get(), nullptr, 0);
  context_->VSSetConstantBuffers(0, 1, shown_.GetAddressOf());
  context_->PSSetSamplers(0, 1, between_pixels_.GetAddressOf());
  context_->PSSetShaderResources(0, 1, &picture);
  // The format of the view chooses the plane.
  const auto draw = [&](DXGI_FORMAT plane, ID3D11PixelShader* shader, int across, int down) {
    D3D11_RENDER_TARGET_VIEW_DESC about = {};
    about.Format = plane;
    about.ViewDimension = D3D11_RTV_DIMENSION_TEXTURE2D;
    ComPtr<ID3D11RenderTargetView> view;
    Check(device_->CreateRenderTargetView(to, &about, &view), "CreateRenderTargetView");
    context_->OMSetRenderTargets(1, view.GetAddressOf(), nullptr);
    const D3D11_VIEWPORT whole = {
        0, 0, static_cast<float>(across), static_cast<float>(down), 0, 1};
    context_->RSSetViewports(1, &whole);
    context_->PSSetShader(shader, nullptr, 0);
    context_->Draw(3, 0);
  };
  draw(DXGI_FORMAT_R8_UNORM, to_y_.Get(), width, height);
  draw(DXGI_FORMAT_R8G8_UNORM, to_uv_.Get(), width / 2, height / 2);
  // Do not hold on to either picture.
  context_->ClearState();
}

}  // namespace hw_share
