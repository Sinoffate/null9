// The graphics card that Flutter draws with, and what turns pictures into RGB there.
#pragma once

#include <d3d11_4.h>
#include <wrl/client.h>

#include <atomic>
#include <memory>
#include <mutex>

namespace hw_show {

// Made once for a card, and used by all pictures on it.
struct Tools {
  Microsoft::WRL::ComPtr<ID3D11Device> device;
  Microsoft::WRL::ComPtr<ID3D11DeviceContext3> context;
  Microsoft::WRL::ComPtr<ID3D11VertexShader> whole_picture;
  Microsoft::WRL::ComPtr<ID3D11PixelShader> to_rgb;
  Microsoft::WRL::ComPtr<ID3D11Buffer> settings;
  // Held while one picture is drawn, because they share the context.
  std::mutex drawing;
  // Whether the card did not finish the last picture in time.
  std::atomic<bool> is_stuck = false;
};

class Card {
 public:
  // Null if this card can't do it, which it has to show with a small picture. Then pictures have to
  // take the way they took before. A "card" that is really the processor only counts with
  // `allow_processor`, for tests.
  static std::shared_ptr<Card> Open(IDXGIAdapter* adapter, bool allow_processor = false) noexcept;

  // Whether Windows draws on the processor because there is no driver for a card. Moving the
  // conversion there would only make it slower.
  static bool IsProcessor(const DXGI_ADAPTER_DESC1& about) noexcept;

  explicit Card(Microsoft::WRL::ComPtr<IDXGIAdapter> adapter);

  // Makes new ones after Windows has reset the card, such as for a new driver. Throws Failure.
  std::shared_ptr<Tools> tools();

  // Null if they have to be made first, which can take a while.
  std::shared_ptr<Tools> ready_tools();

 private:
  const Microsoft::WRL::ComPtr<IDXGIAdapter> adapter_;
  // Held while they are made, so that only one thread does.
  std::mutex making_;
  // Only held to look at tools_.
  std::mutex mutex_;
  std::shared_ptr<Tools> tools_;
};

}  // namespace hw_show
