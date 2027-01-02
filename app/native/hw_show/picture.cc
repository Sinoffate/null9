#include "picture.h"

#include <cstdint>
#include <cstring>
#include <utility>

#include "card_failure.h"

namespace hw_show {

namespace {

constexpr int kLargest = D3D10_REQ_TEXTURE2D_U_OR_V_DIMENSION;
// The largest screen that people have (8K). Whoever shares decides the size, and one video of this
// one already takes 450 MB of the card's memory.
constexpr int64_t kMostPixels = int64_t{7680} * 4320;
constexpr DWORD kLongestWait = 1000;
constexpr DWORD kLongestWaitOfFlutter = 100;

// As in the shader.
struct Settings {
  int across[2];
  int down[2];
  int start[2];
  int unused[2];
};

Settings Turned(int turn, int width, int height) {
  switch (turn) {
    case 90:
      return {{0, -1}, {1, 0}, {0, height - 1}, {}};
    case 180:
      return {{-1, 0}, {0, -1}, {width - 1, height - 1}, {}};
    case 270:
      return {{0, 1}, {-1, 0}, {width - 1, 0}, {}};
    default:
      return {{1, 0}, {0, 1}, {0, 0}, {}};
  }
}

}  // namespace

Picture::Picture(std::shared_ptr<Card> card) : card_(std::move(card)) {}

Picture::~Picture() {
  if (done_) CloseHandle(done_);
}

std::optional<Shown> Picture::Draw(const Planes& from, int turn, Thread thread) noexcept {
  try {
    if (from.width < 1 || from.height < 1 || from.width > kLargest || from.height > kLargest ||
        int64_t{from.width} * from.height > kMostPixels || !from.y || !from.u || !from.v) {
      throw Failure{E_INVALIDARG, Step::kSize};
    }
    const bool is_flutter = thread == Thread::kFlutter;
    const auto tools = is_flutter ? card_->ready_tools() : card_->tools();
    if (!tools || (is_flutter && tools->is_stuck)) return std::nullopt;
    const int half_width = (from.width + 1) / 2;
    const int half_height = (from.height + 1) / 2;
    Fill(tools, planes_[0], from.width, from.height, from.y, from.stride_y);
    Fill(tools, planes_[1], half_width, half_height, from.u, from.stride_u);
    Fill(tools, planes_[2], half_width, half_height, from.v, from.stride_v);

    Target& target = targets_[next_];
    const bool is_sideways = turn == 90 || turn == 270;
    Prepare(tools, target, is_sideways ? from.height : from.width,
            is_sideways ? from.width : from.height);
    Render(*tools, target, turn, is_flutter ? kLongestWaitOfFlutter : kLongestWait);
    next_ = (next_ + 1) % targets_.size();
    return target.shown;
  } catch (const Failure& failure) {
    Report(failure);
    return std::nullopt;
  } catch (...) {
    return std::nullopt;
  }
}

void Picture::Fill(const std::shared_ptr<Tools>& tools, Plane& plane, int width, int height,
                   const uint8_t* from, int stride) {
  if (plane.tools != tools || plane.width != width || plane.height != height) {
    plane = {};
    const CD3D11_TEXTURE2D_DESC wanted(DXGI_FORMAT_R8_UNORM, width, height, 1, 1,
                                       D3D11_BIND_SHADER_RESOURCE, D3D11_USAGE_DYNAMIC,
                                       D3D11_CPU_ACCESS_WRITE);
    Check(tools->device->CreateTexture2D(&wanted, nullptr, &plane.texture), Step::kPlanes);
    Check(tools->device->CreateShaderResourceView(plane.texture.Get(), nullptr, &plane.view),
          Step::kPlanes);
    plane.tools = tools;
    plane.width = width;
    plane.height = height;
  }
  D3D11_MAPPED_SUBRESOURCE mapped = {};
  Check(tools->context->Map(plane.texture.Get(), 0, D3D11_MAP_WRITE_DISCARD, 0, &mapped),
        Step::kPlanes);
  auto* to = static_cast<uint8_t*>(mapped.pData);
  for (int row = 0; row < height; ++row, to += mapped.RowPitch, from += stride) {
    std::memcpy(to, from, static_cast<size_t>(width));
  }
  tools->context->Unmap(plane.texture.Get(), 0);
}

void Picture::Prepare(const std::shared_ptr<Tools>& tools, Target& target, int width, int height) {
  if (target.tools == tools && target.shown.width == width && target.shown.height == height) {
    return;
  }
  target = {};
  // Flutter opens it on a device of its own, so it has to be shared.
  const CD3D11_TEXTURE2D_DESC wanted(DXGI_FORMAT_B8G8R8A8_UNORM, width, height, 1, 1,
                                     D3D11_BIND_RENDER_TARGET | D3D11_BIND_SHADER_RESOURCE,
                                     D3D11_USAGE_DEFAULT, 0, 1, 0, D3D11_RESOURCE_MISC_SHARED);
  Target made;
  Check(tools->device->CreateTexture2D(&wanted, nullptr, &made.texture), Step::kSharedPicture);
  Check(tools->device->CreateRenderTargetView(made.texture.Get(), nullptr, &made.view),
        Step::kSharedPicture);
  Microsoft::WRL::ComPtr<IDXGIResource> resource;
  Check(made.texture.As(&resource), Step::kSharedPicture);
  Check(resource->GetSharedHandle(&made.shown.handle), Step::kSharedPicture);
  made.tools = tools;
  made.shown.width = width;
  made.shown.height = height;
  target = std::move(made);
}

void Picture::Render(Tools& tools, const Target& target, int turn, DWORD longest_wait) {
  if (!done_) done_ = CreateEventW(nullptr, FALSE, FALSE, nullptr);
  if (!done_) throw Failure{HRESULT_FROM_WIN32(GetLastError()), Step::kWaiting};

  const Settings settings = Turned(turn, planes_[0].width, planes_[0].height);
  ID3D11ShaderResourceView* const planes[] = {planes_[0].view.Get(), planes_[1].view.Get(),
                                              planes_[2].view.Get()};
  const D3D11_VIEWPORT whole = {
      0, 0, static_cast<float>(target.shown.width), static_cast<float>(target.shown.height), 0, 1};
  {
    const std::lock_guard<std::mutex> lock(tools.drawing);
    ID3D11DeviceContext3* const context = tools.context.Get();
    context->UpdateSubresource(tools.settings.Get(), 0, nullptr, &settings, 0, 0);
    context->IASetPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
    context->VSSetShader(tools.whole_picture.Get(), nullptr, 0);
    context->PSSetShader(tools.to_rgb.Get(), nullptr, 0);
    context->PSSetConstantBuffers(0, 1, tools.settings.GetAddressOf());
    context->PSSetShaderResources(0, ARRAYSIZE(planes), planes);
    context->RSSetViewports(1, &whole);
    context->OMSetRenderTargets(1, target.view.GetAddressOf(), nullptr);
    context->Draw(3, 0);
    context->ClearState();
    context->Flush1(D3D11_CONTEXT_TYPE_ALL, done_);
  }
  // Nothing else keeps Flutter's device from showing a picture that is only half drawn.
  const HRESULT reset = tools.device->GetDeviceRemovedReason();
  const bool is_done =
      SUCCEEDED(reset) && WaitForSingleObject(done_, longest_wait) == WAIT_OBJECT_0;
  if (!is_done) {
    // It could still be set later, and must not count for the next picture then.
    CloseHandle(done_);
    done_ = nullptr;
    Check(reset, Step::kDrawing);
    tools.is_stuck = true;
    throw Failure{DXGI_ERROR_WAIT_TIMEOUT, Step::kWaiting};
  }
  tools.is_stuck = false;
}

}  // namespace hw_show
