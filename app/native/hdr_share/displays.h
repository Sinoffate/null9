// Finds out which screens show HDR now, and how bright they are.
#pragma once

#include <dxgi1_6.h>
#include <wrl/client.h>

#include <optional>
#include <string>
#include <vector>

#include "to_sdr.h"

namespace hdr_share {

struct Display {
  HMONITOR monitor;
  std::wstring name;
  bool is_hdr;
  float peak;
  Microsoft::WRL::ComPtr<IDXGIAdapter1> adapter;
  LUID adapter_id;
};

class Displays {
 public:
  // Looks at the screens again if Windows says that something has changed, such as HDR
  // being turned on. Otherwise this costs almost nothing.
  void Refresh();

  std::optional<Display> Find(HMONITOR monitor) const;
  std::optional<Display> Find(const std::wstring& name) const;

  // For tests: the same screen, as if it were connected to the next graphics card.
  Display OnNextCard(Display display) const;

 private:
  Microsoft::WRL::ComPtr<IDXGIFactory1> factory_;
  std::vector<Display> displays_;
};

// The name of a screen from its number in flutter_webrtc's list. Empty if there is none.
std::wstring ScreenName(int number);

// How bright the screen shows ordinary white now, in nits, or nothing if Windows does not
// say.
std::optional<float> WhiteOf(const std::wstring& name);

}  // namespace hdr_share
