#include "displays.h"

#include <winrt/base.h>

namespace hdr_share {

using Microsoft::WRL::ComPtr;

void Displays::Refresh() {
  if (factory_ && factory_->IsCurrent()) return;
  displays_.clear();
  winrt::check_hresult(CreateDXGIFactory1(IID_PPV_ARGS(factory_.ReleaseAndGetAddressOf())));

  ComPtr<IDXGIAdapter1> adapter;
  for (UINT i = 0; SUCCEEDED(factory_->EnumAdapters1(i, adapter.ReleaseAndGetAddressOf())); i++) {
    DXGI_ADAPTER_DESC1 about_adapter;
    if (FAILED(adapter->GetDesc1(&about_adapter))) continue;
    ComPtr<IDXGIOutput> output;
    for (UINT j = 0; SUCCEEDED(adapter->EnumOutputs(j, output.ReleaseAndGetAddressOf())); j++) {
      // Without this, Windows is too old for HDR.
      ComPtr<IDXGIOutput6> newer;
      DXGI_OUTPUT_DESC1 about;
      if (FAILED(output.As(&newer)) || FAILED(newer->GetDesc1(&about))) continue;
      displays_.push_back({about.Monitor, about.DeviceName,
                           about.ColorSpace == DXGI_COLOR_SPACE_RGB_FULL_G2084_NONE_P2020,
                           about.MaxLuminance, adapter, about_adapter.AdapterLuid});
    }
  }
}

std::optional<Display> Displays::Find(HMONITOR monitor) const {
  for (const auto& display : displays_) {
    if (display.monitor == monitor) return display;
  }
  return std::nullopt;
}

std::optional<Display> Displays::Find(const std::wstring& name) const {
  for (const auto& display : displays_) {
    if (display.name == name) return display;
  }
  return std::nullopt;
}

Display Displays::OnNextCard(Display display) const {
  ComPtr<IDXGIAdapter1> adapter;
  for (UINT i = 0; SUCCEEDED(factory_->EnumAdapters1(i, adapter.ReleaseAndGetAddressOf())); i++) {
    DXGI_ADAPTER_DESC1 about;
    winrt::check_hresult(adapter->GetDesc1(&about));
    if (about.AdapterLuid.LowPart == display.adapter_id.LowPart &&
        about.AdapterLuid.HighPart == display.adapter_id.HighPart) {
      continue;
    }
    display.adapter = adapter;
    display.adapter_id = about.AdapterLuid;
    break;
  }
  return display;
}

std::wstring ScreenName(int number) {
  DISPLAY_DEVICEW device = {};
  device.cb = sizeof(device);
  if (number < 0 || !EnumDisplayDevicesW(nullptr, static_cast<DWORD>(number), &device, 0)) {
    return L"";
  }
  return device.DeviceName;
}

std::optional<float> WhiteOf(const std::wstring& name) {
  std::vector<DISPLAYCONFIG_PATH_INFO> paths;
  std::vector<DISPLAYCONFIG_MODE_INFO> modes;
  LONG result;
  do {
    UINT32 path_count = 0;
    UINT32 mode_count = 0;
    if (GetDisplayConfigBufferSizes(QDC_ONLY_ACTIVE_PATHS, &path_count, &mode_count) !=
        ERROR_SUCCESS) {
      return std::nullopt;
    }
    paths.resize(path_count);
    modes.resize(mode_count);
    result = QueryDisplayConfig(QDC_ONLY_ACTIVE_PATHS, &path_count, paths.data(), &mode_count,
                                modes.data(), nullptr);
    paths.resize(path_count);
    // Someone plugged in a screen between the two calls.
  } while (result == ERROR_INSUFFICIENT_BUFFER);
  if (result != ERROR_SUCCESS) return std::nullopt;

  for (const auto& path : paths) {
    DISPLAYCONFIG_SOURCE_DEVICE_NAME source = {};
    source.header.type = DISPLAYCONFIG_DEVICE_INFO_GET_SOURCE_NAME;
    source.header.size = sizeof(source);
    source.header.adapterId = path.sourceInfo.adapterId;
    source.header.id = path.sourceInfo.id;
    if (DisplayConfigGetDeviceInfo(&source.header) != ERROR_SUCCESS ||
        name != source.viewGdiDeviceName) {
      continue;
    }
    DISPLAYCONFIG_SDR_WHITE_LEVEL white = {};
    white.header.type = DISPLAYCONFIG_DEVICE_INFO_GET_SDR_WHITE_LEVEL;
    white.header.size = sizeof(white);
    white.header.adapterId = path.targetInfo.adapterId;
    white.header.id = path.targetInfo.id;
    if (DisplayConfigGetDeviceInfo(&white.header) == ERROR_SUCCESS && white.SDRWhiteLevel > 0) {
      // 1000 stands for 80 nits.
      return static_cast<float>(white.SDRWhiteLevel) * 80.0f / 1000.0f;
    }
  }
  return std::nullopt;
}

}  // namespace hdr_share
