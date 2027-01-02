#include "card.h"

#include <d3dcompiler.h>

#include <utility>

#include "card_failure.h"
#include "picture.h"

namespace hw_show {

using Microsoft::WRL::ComPtr;

namespace {

// The same whole numbers as in libyuv, which did this on the processor: BT.601 with limited
// range, times 64. Like there, four pixels share one color, without blending it into the next
// four.
constexpr char kShaders[] = R"(
Texture2D<float> y_plane : register(t0);
Texture2D<float> u_plane : register(t1);
Texture2D<float> v_plane : register(t2);

cbuffer Settings : register(b0) {
  // Where a pixel comes from: from = across * x + down * y + start.
  int2 across;
  int2 down;
  int2 start;
  int2 unused;
};

float4 WholePicture(uint corner : SV_VertexID) : SV_Position {
  return float4(corner == 1 ? 3 : -1, corner == 2 ? -3 : 1, 0, 1);
}

float4 ToRgb(float4 place : SV_Position) : SV_Target {
  int2 to = int2(place.xy);
  int2 from = across * to.x + down * to.y + start;
  uint y = round(y_plane.Load(int3(from, 0)) * 255);
  int u = (int)round(u_plane.Load(int3(from >> 1, 0)) * 255) - 128;
  int v = (int)round(v_plane.Load(int3(from >> 1, 0)) * 255) - 128;
  int light = (int)((y * 257 * 18997) >> 16) - 1160;
  int3 color = int3(light + 102 * v, light - 25 * u - 52 * v, light + 128 * u) >> 6;
  return float4(saturate(color / 255.0), 1);
}
)";

ComPtr<ID3DBlob> Compile(const char* function, const char* target) {
  ComPtr<ID3DBlob> code;
  ComPtr<ID3DBlob> errors;
  Check(
      D3DCompile(kShaders, sizeof(kShaders) - 1, nullptr, nullptr, nullptr, function, target,
                 D3DCOMPILE_ENABLE_STRICTNESS | D3DCOMPILE_WARNINGS_ARE_ERRORS, 0, &code, &errors),
      Step::kShaders);
  return code;
}

std::shared_ptr<Tools> MakeTools(IDXGIAdapter* adapter) {
  auto tools = std::make_shared<Tools>();
  constexpr D3D_FEATURE_LEVEL kLevels[] = {D3D_FEATURE_LEVEL_11_0, D3D_FEATURE_LEVEL_10_1,
                                           D3D_FEATURE_LEVEL_10_0};
  ComPtr<ID3D11DeviceContext> context;
  Check(D3D11CreateDevice(adapter, D3D_DRIVER_TYPE_UNKNOWN, nullptr,
                          D3D11_CREATE_DEVICE_BGRA_SUPPORT, kLevels, ARRAYSIZE(kLevels),
                          D3D11_SDK_VERSION, &tools->device, nullptr, &context),
        Step::kOpening);
  Check(context.As(&tools->context), Step::kOpening);
  ComPtr<ID3D11Multithread> threads;
  Check(context.As(&threads), Step::kOpening);
  // Each picture fills its own planes, at the same time as others.
  threads->SetMultithreadProtected(TRUE);

  const auto vertex = Compile("WholePicture", "vs_4_0");
  Check(tools->device->CreateVertexShader(vertex->GetBufferPointer(), vertex->GetBufferSize(),
                                          nullptr, &tools->whole_picture),
        Step::kShaders);
  const auto pixel = Compile("ToRgb", "ps_4_0");
  Check(tools->device->CreatePixelShader(pixel->GetBufferPointer(), pixel->GetBufferSize(), nullptr,
                                         &tools->to_rgb),
        Step::kShaders);
  const CD3D11_BUFFER_DESC settings(8 * sizeof(int), D3D11_BIND_CONSTANT_BUFFER);
  Check(tools->device->CreateBuffer(&settings, nullptr, &tools->settings), Step::kOpening);
  return tools;
}

}  // namespace

std::shared_ptr<Card> Card::Open(IDXGIAdapter* adapter, bool allow_processor) noexcept {
  try {
    if (!adapter) return nullptr;
    ComPtr<IDXGIAdapter1> newer;
    DXGI_ADAPTER_DESC1 about = {};
    Check(adapter->QueryInterface(IID_PPV_ARGS(&newer)), Step::kOpening);
    Check(newer->GetDesc1(&about), Step::kOpening);
    if (IsProcessor(about) && !allow_processor) return nullptr;
    auto card = std::make_shared<Card>(adapter);
    // A driver can open and still refuse the planes or a shared picture. Later would be too late
    // to go back to the old way.
    constexpr uint8_t kGray[] = {128, 128, 128, 128};
    Picture picture(card);
    if (!picture.Draw({2, 2, kGray, kGray, kGray, 2, 1, 1}, 0)) return nullptr;
    return card;
  } catch (const Failure& failure) {
    Report(failure);
    return nullptr;
  } catch (...) {
    return nullptr;
  }
}

bool Card::IsProcessor(const DXGI_ADAPTER_DESC1& about) noexcept {
  // Where it is the only one, Windows lists it once more without the flag. These are its numbers,
  // "Microsoft Basic Render Driver".
  return about.Flags & DXGI_ADAPTER_FLAG_SOFTWARE ||
         (about.VendorId == 0x1414 && about.DeviceId == 0x8c);
}

Card::Card(ComPtr<IDXGIAdapter> adapter) : adapter_(std::move(adapter)) {}

std::shared_ptr<Tools> Card::tools() {
  const std::lock_guard<std::mutex> making(making_);
  if (auto ready = ready_tools()) return ready;
  auto made = MakeTools(adapter_.Get());
  const std::lock_guard<std::mutex> lock(mutex_);
  tools_ = made;
  return made;
}

std::shared_ptr<Tools> Card::ready_tools() {
  const std::lock_guard<std::mutex> lock(mutex_);
  if (tools_ && FAILED(tools_->device->GetDeviceRemovedReason())) tools_.reset();
  return tools_;
}

}  // namespace hw_show
