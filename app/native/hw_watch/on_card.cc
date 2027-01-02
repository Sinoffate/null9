#include "on_card.h"

#include <dxgi1_6.h>

#include "failure.h"

namespace hw_watch {

using Microsoft::WRL::ComPtr;

bool CanDecode(ID3D11Device* device, const GUID& profile, int width, int height) {
  ComPtr<ID3D11VideoDevice> video;
  if (FAILED(device->QueryInterface(IID_PPV_ARGS(&video)))) return false;
  BOOL is_known = FALSE;
  if (FAILED(video->CheckVideoDecoderFormat(&profile, DXGI_FORMAT_NV12, &is_known)) ||
      !is_known) {
    return false;
  }
  D3D11_VIDEO_DECODER_DESC about = {};
  about.Guid = profile;
  about.SampleWidth = static_cast<UINT>(width);
  about.SampleHeight = static_cast<UINT>(height);
  about.OutputFormat = DXGI_FORMAT_NV12;
  UINT ways = 0;
  return SUCCEEDED(video->GetVideoDecoderConfigCount(&about, &ways)) && ways > 0;
}

ComPtr<ID3D11Device> FindCard(const GUID& profile) {
  ComPtr<IDXGIFactory1> factory;
  Check(CreateDXGIFactory1(IID_PPV_ARGS(&factory)), "CreateDXGIFactory1");
  ComPtr<IDXGIAdapter1> adapter;
  for (UINT i = 0; factory->EnumAdapters1(i, adapter.ReleaseAndGetAddressOf()) == S_OK; ++i) {
    DXGI_ADAPTER_DESC1 about = {};
    if (FAILED(adapter->GetDesc1(&about)) || about.Flags & DXGI_ADAPTER_FLAG_SOFTWARE) continue;
    ComPtr<ID3D11Device> device;
    if (FAILED(D3D11CreateDevice(adapter.Get(), D3D_DRIVER_TYPE_UNKNOWN, nullptr,
                                 D3D11_CREATE_DEVICE_VIDEO_SUPPORT, nullptr, 0,
                                 D3D11_SDK_VERSION, &device, nullptr, nullptr))) {
      continue;
    }
    ComPtr<ID3D11Multithread> threads;
    if (!CanDecode(device.Get(), profile, 1920, 1088) || FAILED(device.As(&threads))) continue;
    // Windows' decoder has threads of its own.
    threads->SetMultithreadProtected(TRUE);
    return device;
  }
  throw Failure{DXGI_ERROR_NOT_FOUND, "finding a graphics card"};
}

void ReadBack::Read(ID3D11Device* device, ID3D11Texture2D* texture, UINT index,
                    const Shape& shape, const TakePlanes& take) {
  D3D11_TEXTURE2D_DESC about = {};
  texture->GetDesc(&about);
  if (about.Format != DXGI_FORMAT_NV12 || about.Width < static_cast<UINT>(shape.coded_width) ||
      about.Height < static_cast<UINT>(shape.coded_height)) {
    throw Failure{E_UNEXPECTED, "a picture of another kind"};
  }
  if (!readable_ || width_ != about.Width || height_ != about.Height) {
    about.MipLevels = 1;
    about.ArraySize = 1;
    about.BindFlags = 0;
    about.MiscFlags = 0;
    about.Usage = D3D11_USAGE_STAGING;
    about.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
    Check(device->CreateTexture2D(&about, nullptr, readable_.ReleaseAndGetAddressOf()),
          "a readable picture");
    width_ = about.Width;
    height_ = about.Height;
  }
  ComPtr<ID3D11DeviceContext> context;
  device->GetImmediateContext(&context);
  context->CopySubresourceRegion(readable_.Get(), 0, 0, 0, 0, texture, index, nullptr);
  D3D11_MAPPED_SUBRESOURCE mapped = {};
  Check(context->Map(readable_.Get(), 0, D3D11_MAP_READ, 0, &mapped), "reading the picture");
  const auto* const bytes = static_cast<const uint8_t*>(mapped.pData);
  take({bytes, bytes + static_cast<size_t>(mapped.RowPitch) * height_,
        static_cast<int>(mapped.RowPitch)});
  context->Unmap(readable_.Get(), 0);
}

}  // namespace hw_watch
