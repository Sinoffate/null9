#include "screenshot.h"

#include <d3d11.h>
#include <dwmapi.h>
#include <shellscalingapi.h>
#include <windows.h>
#include <wrl/client.h>

#include <chrono>
#include <memory>
#include <optional>
#include <string>
#include <thread>
#include <utility>
#include <vector>

#include "displays.h"
#include "hdr_share.h"

namespace {

using Microsoft::WRL::ComPtr;
using Clock = std::chrono::steady_clock;

// How long to wait for the first picture of an HDR screen.
constexpr auto kPatience = std::chrono::milliseconds(2500);

struct Screen {
  HMONITOR monitor;
  std::wstring name;
  RECT area;

  int width() const { return area.right - area.left; }
  int height() const { return area.bottom - area.top; }
};

using Pixels = std::unique_ptr<uint8_t[]>;

std::vector<Screen> AllScreens() {
  std::vector<Screen> screens;
  EnumDisplayMonitors(
      nullptr, nullptr,
      [](HMONITOR monitor, HDC, RECT*, LPARAM data) -> BOOL {
        MONITORINFOEXW about = {};
        about.cbSize = sizeof(about);
        if (GetMonitorInfoW(monitor, &about) && !IsRectEmpty(&about.rcMonitor)) {
          reinterpret_cast<std::vector<Screen>*>(data)->push_back(
              {monitor, about.szDevice, about.rcMonitor});
        }
        return TRUE;
      },
      reinterpret_cast<LPARAM>(&screens));
  return screens;
}

// Hides this program's own windows from every picture, and shows them again at the end.
class OwnWindows {
 public:
  OwnWindows() {
    EnumWindows(
        [](HWND window, LPARAM data) -> BOOL {
          DWORD process = 0;
          GetWindowThreadProcessId(window, &process);
          if (process == GetCurrentProcessId() && IsWindowVisible(window)) {
            reinterpret_cast<OwnWindows*>(data)->Hide(window);
          }
          return TRUE;
        },
        reinterpret_cast<LPARAM>(this));
    // The screen shows it with the next picture, and what is on its way now is still an old one.
    if (!before_.empty()) {
      for (int i = 0; i < 3; i++) DwmFlush();
    }
  }
  ~OwnWindows() {
    for (const auto& [window, affinity] : before_) SetWindowDisplayAffinity(window, affinity);
  }
  OwnWindows(const OwnWindows&) = delete;
  OwnWindows& operator=(const OwnWindows&) = delete;

  bool are_hidden() const { return are_hidden_; }

 private:
  void Hide(HWND window) {
    DWORD before = WDA_NONE;
    GetWindowDisplayAffinity(window, &before);
    // Before version 2004, Windows shows a black window in its place. That says nothing either.
    if (SetWindowDisplayAffinity(window, WDA_EXCLUDEFROMCAPTURE) ||
        SetWindowDisplayAffinity(window, WDA_MONITOR)) {
      before_.emplace_back(window, before);
    } else if (IsWindow(window)) {
      are_hidden_ = false;
    }
  }

  std::vector<std::pair<HWND, DWORD>> before_;
  bool are_hidden_ = true;
};

// The ordinary way. Of an HDR screen it gives washed out colors.
Pixels TakeOrdinary(const Screen& screen) {
  const HDC from = GetDC(nullptr);
  if (!from) return nullptr;
  const HDC to = CreateCompatibleDC(from);
  BITMAPINFO about = {};
  about.bmiHeader.biSize = sizeof(about.bmiHeader);
  about.bmiHeader.biWidth = screen.width();
  about.bmiHeader.biHeight = -screen.height();
  about.bmiHeader.biPlanes = 1;
  about.bmiHeader.biBitCount = 32;
  about.bmiHeader.biCompression = BI_RGB;
  void* bits = nullptr;
  const HBITMAP bitmap = CreateDIBSection(from, &about, DIB_RGB_COLORS, &bits, nullptr, 0);
  Pixels pixels;
  if (to && bitmap) {
    const HGDIOBJ before = SelectObject(to, bitmap);
    if (BitBlt(to, 0, 0, screen.width(), screen.height(), from, screen.area.left, screen.area.top,
               SRCCOPY)) {
      GdiFlush();
      const size_t size = static_cast<size_t>(screen.width()) * screen.height() * 4;
      pixels = std::make_unique<uint8_t[]>(size);
      const auto* bgrx = static_cast<const uint8_t*>(bits);
      for (size_t i = 0; i < size; i += 4) {
        pixels[i] = bgrx[i + 2];
        pixels[i + 1] = bgrx[i + 1];
        pixels[i + 2] = bgrx[i];
        pixels[i + 3] = 255;
      }
    }
    SelectObject(to, before);
  }
  if (bitmap) DeleteObject(bitmap);
  if (to) DeleteDC(to);
  ReleaseDC(nullptr, from);
  return pixels;
}

Pixels Read(const hdr_share::OnCard& picture, const Screen& screen) {
  // The screen changed its size just now.
  if (picture.width != screen.width() || picture.height != screen.height()) return nullptr;
  ComPtr<ID3D11Resource> resource;
  picture.picture->GetResource(&resource);
  ComPtr<ID3D11Texture2D> texture;
  if (FAILED(resource.As(&texture))) return nullptr;
  D3D11_TEXTURE2D_DESC about;
  texture->GetDesc(&about);
  if (about.Format != DXGI_FORMAT_R8G8B8A8_UNORM) return nullptr;
  about.Usage = D3D11_USAGE_STAGING;
  about.BindFlags = 0;
  about.MiscFlags = 0;
  about.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
  ComPtr<ID3D11Texture2D> readable;
  if (FAILED(picture.device->CreateTexture2D(&about, nullptr, &readable))) return nullptr;
  ComPtr<ID3D11DeviceContext> context;
  picture.device->GetImmediateContext(&context);
  context->CopyResource(readable.Get(), texture.Get());
  D3D11_MAPPED_SUBRESOURCE mapped;
  if (FAILED(context->Map(readable.Get(), 0, D3D11_MAP_READ, 0, &mapped))) return nullptr;
  const size_t row_size = static_cast<size_t>(picture.width) * 4;
  auto pixels = std::make_unique<uint8_t[]>(row_size * picture.height);
  for (int row = 0; row < picture.height; row++) {
    const auto* from = static_cast<const uint8_t*>(mapped.pData) + row * mapped.RowPitch;
    uint8_t* to = pixels.get() + row * row_size;
    for (size_t i = 0; i < row_size; i += 4) {
      to[i] = from[i];
      to[i + 1] = from[i + 1];
      to[i + 2] = from[i + 2];
      to[i + 3] = 255;
    }
  }
  context->Unmap(readable.Get(), 0);
  return pixels;
}

// With the colors that the person sees, made the same way as those of a share.
Pixels TakeHdr(const Screen& screen, float test_peak) {
  int number = 0;
  for (; hdr_share::ScreenName(number) != screen.name; number++) {
    if (hdr_share::ScreenName(number).empty()) return nullptr;
  }
  hdr_share::Options options;
  options.with_cursor = false;
  options.test_peak = test_peak;
  const auto share = hdr_share::ForScreen(number, options);
  Pixels pixels;
  const auto until = Clock::now() + kPatience;
  while (!pixels && Clock::now() < until) {
    const auto answer = share->NextOnCard(
        [&](const hdr_share::OnCard& picture) { pixels = Read(picture, screen); });
    if (answer == hdr_share::Answer::kUseOrdinary) return nullptr;
    if (!pixels) std::this_thread::sleep_for(std::chrono::milliseconds(5));
  }
  return pixels;
}

int32_t Take(bool without_own_windows, float test_peak, Null9Screen** result) {
  std::optional<OwnWindows> own;
  if (without_own_windows) {
    own.emplace();
    if (!own->are_hidden()) return kNull9OwnWindowsStay;
  }
  const std::vector<Screen> screens = AllScreens();
  hdr_share::Displays displays;
  displays.Refresh();

  // The ordinary ones first: they take no time, and the others can take a moment.
  std::vector<Pixels> pictures(screens.size());
  std::vector<bool> is_hdr(screens.size());
  for (size_t i = 0; i < screens.size(); i++) {
    const auto display = displays.Find(screens[i].monitor);
    is_hdr[i] = test_peak > 0 || (display && display->is_hdr);
    if (!is_hdr[i]) pictures[i] = TakeOrdinary(screens[i]);
  }
  for (size_t i = 0; i < screens.size(); i++) {
    if (!is_hdr[i]) continue;
    pictures[i] = TakeHdr(screens[i], test_peak);
    // In a test, this must not look as if it had worked.
    if (!pictures[i] && test_peak == 0) pictures[i] = TakeOrdinary(screens[i]);
  }

  std::vector<Null9Screen> taken;
  for (size_t i = 0; i < screens.size(); i++) {
    if (!pictures[i]) continue;
    UINT dpi_x = 96;
    UINT dpi_y = 96;
    GetDpiForMonitor(screens[i].monitor, MDT_EFFECTIVE_DPI, &dpi_x, &dpi_y);
    taken.push_back({screens[i].area.left, screens[i].area.top, screens[i].width(),
                     screens[i].height(), dpi_x / 96.0, nullptr});
  }
  if (taken.empty()) return kNull9NoPicture;
  auto all = std::make_unique<Null9Screen[]>(taken.size());
  size_t at = 0;
  for (auto& picture : pictures) {
    if (!picture) continue;
    all[at] = taken[at];
    all[at++].pixels = picture.release();
  }
  *result = all.release();
  return static_cast<int32_t>(taken.size());
}

}  // namespace

int32_t null9_screenshot_take(int32_t without_own_windows, float test_peak, Null9Screen** screens) {
  // Real pixels on every screen, whatever this thread had before.
  const auto before = SetThreadDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
  int32_t answer = kNull9NoPicture;
  try {
    answer = Take(without_own_windows != 0, test_peak, screens);
  } catch (...) {
    // For example, there is no memory left for it.
  }
  if (before) SetThreadDpiAwarenessContext(before);
  return answer;
}

void null9_screenshot_free(Null9Screen* screens, int32_t count) {
  for (int32_t i = 0; i < count; i++) delete[] screens[i].pixels;
  delete[] screens;
}
