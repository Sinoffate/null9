#include "hdr_share.h"

#include <d3d11_4.h>
#include <dwmapi.h>
#include <windows.graphics.capture.interop.h>
#include <windows.graphics.directx.direct3d11.interop.h>
#include <winrt/Windows.Foundation.Metadata.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Graphics.Capture.h>
#include <winrt/Windows.Graphics.DirectX.Direct3D11.h>
#include <winrt/Windows.Graphics.DirectX.h>
#include <winrt/Windows.Security.Authorization.AppCapabilityAccess.h>

#include <algorithm>
#include <chrono>
#include <exception>
#include <memory>
#include <optional>
#include <string>
#include <utility>

#include "displays.h"
#include "to_sdr.h"

namespace hdr_share {

namespace {

namespace capture = winrt::Windows::Graphics::Capture;
namespace directx = winrt::Windows::Graphics::DirectX;
using Microsoft::WRL::ComPtr;
using winrt::check_hresult;
using winrt::Windows::Foundation::Metadata::ApiInformation;
using Clock = std::chrono::steady_clock;

constexpr auto kFormat = directx::DirectXPixelFormat::R16G16B16A16Float;
// How often to look whether HDR was turned on or off, or the window moved.
constexpr auto kLookEvery = std::chrono::seconds(1);
// After a window changed size, how long to wait for a picture of the new size.
constexpr auto kResizePatience = std::chrono::milliseconds(200);
constexpr auto kPatience = std::chrono::seconds(2);
// How long to leave it to flutter_webrtc after this failed. Without flutter_webrtc, there is
// no picture at all meanwhile.
constexpr auto kPause = std::chrono::seconds(10);
constexpr auto kShortPause = std::chrono::milliseconds(500);

// Whether Windows lets us leave out the yellow frame that it draws around what is captured.
bool MayHideFrame() {
  if (!ApiInformation::IsPropertyPresent(winrt::name_of<capture::GraphicsCaptureSession>(),
                                         L"IsBorderRequired")) {
    return false;
  }
  // Windows answers for desktop apps without asking the person.
  const auto answer = capture::GraphicsCaptureAccess::RequestAccessAsync(
      capture::GraphicsCaptureAccessKind::Borderless);
  return answer.wait_for(kPatience) == winrt::Windows::Foundation::AsyncStatus::Completed &&
         answer.GetResults() == winrt::Windows::Security::Authorization::AppCapabilityAccess::
                                    AppCapabilityAccessStatus::Allowed;
}

// One capture, on one graphics card.
class Session {
 public:
  Session(const capture::GraphicsCaptureItem& item, IDXGIAdapter1* adapter, const Options& options)
      : size_(item.Size()) {
    check_hresult(D3D11CreateDevice(adapter, D3D_DRIVER_TYPE_UNKNOWN, nullptr,
                                    D3D11_CREATE_DEVICE_BGRA_SUPPORT, nullptr, 0,
                                    D3D11_SDK_VERSION, &device_, nullptr, nullptr));
    // Windows also uses the device, from a thread of its own.
    ComPtr<ID3D11Multithread> threads;
    check_hresult(device_.As(&threads));
    threads->SetMultithreadProtected(TRUE);
    to_sdr_.emplace(device_.Get());

    ComPtr<IDXGIDevice> dxgi;
    check_hresult(device_.As(&dxgi));
    winrt::com_ptr<::IInspectable> inspectable;
    check_hresult(CreateDirect3D11DeviceFromDXGIDevice(dxgi.Get(), inspectable.put()));
    winrt_device_ = inspectable.as<directx::Direct3D11::IDirect3DDevice>();

    pool_ = capture::Direct3D11CaptureFramePool::CreateFreeThreaded(winrt_device_, kFormat, 2,
                                                                    size_);
    // Windows calls this on a thread of its own, and maybe once more after the session is gone.
    pool_.FrameArrived([arrived = arrived_](const auto&, const auto&) { SetEvent(arrived->get()); });
    session_ = pool_.CreateCaptureSession(item);
    if (ApiInformation::IsPropertyPresent(winrt::name_of<capture::GraphicsCaptureSession>(),
                                          L"IsCursorCaptureEnabled")) {
      session_.IsCursorCaptureEnabled(options.with_cursor);
    }
    if (options.frame_rate > 0) AskFor(options.frame_rate);
    static const bool may_hide_frame = MayHideFrame();
    if (may_hide_frame) session_.IsBorderRequired(false);
    session_.StartCapture();
    // Only now, because all of that can take seconds on a computer that is busy.
    started_ = Clock::now();
  }

  ~Session() {
    try {
      if (session_) session_.Close();
      if (pool_) pool_.Close();
    } catch (...) {
      // The graphics card is gone, and the capture with it.
    }
  }
  Session(const Session&) = delete;
  Session& operator=(const Session&) = delete;

  // `take` gets what the picture was drawn with.
  Answer Next(Brightness brightness, const std::function<void(ToSdr&, const OnCard&)>& take) {
    capture::Direct3D11CaptureFrame frame{nullptr};
    while (auto newer = pool_.TryGetNextFrame()) {
      if (frame) frame.Close();
      frame = newer;
    }
    if (!frame) {
      check_hresult(device_->GetDeviceRemovedReason());
      if (has_picture_) return Answer::kSame;
      if (Clock::now() - started_ > kPatience) throw winrt::hresult_error(E_FAIL);
      return Answer::kWait;
    }

    ComPtr<ID3D11Texture2D> texture;
    const auto access =
        frame.Surface().as<::Windows::Graphics::DirectX::Direct3D11::IDirect3DDxgiInterfaceAccess>();
    check_hresult(access->GetInterface(IID_PPV_ARGS(&texture)));
    D3D11_TEXTURE2D_DESC about;
    texture->GetDesc(&about);
    const auto size = frame.ContentSize();
    // After a window grew, its first picture is still cut off at the old size.
    const int width = std::min(size.Width, static_cast<int32_t>(about.Width));
    const int height = std::min(size.Height, static_cast<int32_t>(about.Height));
    if (width > 0 && height > 0) {
      take(*to_sdr_, to_sdr_->Draw(texture.Get(), width, height, brightness));
      has_picture_ = true;
    }
    frame.Close();
    if (size != size_ && size.Width > 0 && size.Height > 0) {
      size_ = size;
      pool_.Recreate(winrt_device_, kFormat, 2, size_);
      cut_off_since_ = Clock::now();
    } else {
      cut_off_since_.reset();
    }
    return width > 0 && height > 0 ? Answer::kNew : Answer::kWait;
  }

  // It can be true for a picture that Next() gave already.
  bool WaitForNew(std::chrono::microseconds patience) const {
    const auto time = std::chrono::duration_cast<std::chrono::milliseconds>(patience).count();
    return WaitForSingleObject(arrived_->get(), static_cast<DWORD>(std::max<int64_t>(time, 0))) ==
           WAIT_OBJECT_0;
  }

  bool has_picture() const { return has_picture_; }
  ToSdr& to_sdr() { return *to_sdr_; }

  // Windows sends no other picture of a window that changed size and then stays still. The
  // last one is cut off at the old size, and only a new capture gives a whole one.
  bool IsStuck() const {
    return cut_off_since_ && Clock::now() - *cut_off_since_ > kResizePatience;
  }

 private:
  // Older versions of Windows can't be told, and always give every picture.
  void AskFor(int frame_rate) {
    if (!ApiInformation::IsPropertyPresent(winrt::name_of<capture::GraphicsCaptureSession>(),
                                           L"MinUpdateInterval")) {
      return;
    }
    // Twice as often as needed, as OBS does: the pictures never come exactly when we look. With
    // less than a millisecond, Windows gives fewer.
    try {
      session_.MinUpdateInterval(std::chrono::microseconds(std::max(500'000 / frame_rate, 1000)));
    } catch (const winrt::hresult_error&) {
      // Then it stays as Windows wants it, which is still a share.
    }
  }

  winrt::Windows::Graphics::SizeInt32 size_;
  Clock::time_point started_;
  bool has_picture_ = false;
  std::optional<Clock::time_point> cut_off_since_;
  ComPtr<ID3D11Device> device_;
  std::optional<ToSdr> to_sdr_;
  directx::Direct3D11::IDirect3DDevice winrt_device_{nullptr};
  // Set when Windows has a new picture, and cleared by whoever waited for it.
  const std::shared_ptr<winrt::handle> arrived_ = [] {
    auto event = std::make_shared<winrt::handle>(CreateEventW(nullptr, FALSE, FALSE, nullptr));
    winrt::check_bool(static_cast<bool>(*event));
    return event;
  }();
  capture::Direct3D11CaptureFramePool pool_{nullptr};
  capture::GraphicsCaptureSession session_{nullptr};
};

class HdrShareImpl : public HdrShare {
 public:
  HdrShareImpl(HWND window, std::wstring screen, Options options)
      : window_(window), screen_(std::move(screen)), options_(options) {}

  Answer Next(const std::function<void(const Planes&)>& take) override {
    return Give([](ToSdr& to_sdr, const OnCard&, const auto& take_it) { to_sdr.Read(take_it); },
                take);
  }

  Answer NextOnCard(const std::function<void(const OnCard&)>& take) override {
    return Give([](ToSdr&, const OnCard& picture, const auto& take_it) { take_it(picture); },
                take);
  }

  bool Again(const std::function<void(const Planes&)>& take) override {
    if (!session_ || !session_->has_picture()) return false;
    try {
      session_->to_sdr().Read(take);
      return true;
    } catch (const winrt::hresult_error&) {
      // Next() finds out why, and starts again.
      return false;
    }
  }

  bool WaitForNew(std::chrono::microseconds patience) override {
    return session_ && session_->WaitForNew(patience);
  }

  // `Give` starts the next one.
  void Renew() override { session_.reset(); }

  std::optional<Place> Mouse() const override {
    // All in real pixels, as in the picture. Otherwise Windows makes up other numbers for a
    // program that doesn't say that it knows of enlarged screens.
    const auto before =
        SetThreadDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
    CURSORINFO mouse = {};
    mouse.cbSize = sizeof(mouse);
    const bool is_shown = GetCursorInfo(&mouse) && mouse.flags == CURSOR_SHOWING;
    SetThreadDpiAwarenessContext(before);
    const auto lies = Lies();
    if (!is_shown || !lies) return std::nullopt;
    const RECT whole = {lies->left, lies->top, lies->right, lies->bottom};
    const POINT at = mouse.ptScreenPos;
    if (!PtInRect(&whole, at)) return std::nullopt;
    return Place{(at.x - whole.left + 0.5) / (whole.right - whole.left),
                 (at.y - whole.top + 0.5) / (whole.bottom - whole.top)};
  }

  std::optional<Bounds> Lies() const override {
    // As in `Mouse`.
    const auto before =
        SetThreadDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
    RECT whole = {};
    bool is_known = false;
    if (window_) {
      // Without the invisible edge around it, which is not in the picture either.
      is_known = SUCCEEDED(
          DwmGetWindowAttribute(window_, DWMWA_EXTENDED_FRAME_BOUNDS, &whole, sizeof(whole)));
    } else if (display_) {
      MONITORINFO about = {};
      about.cbSize = sizeof(about);
      is_known = GetMonitorInfoW(display_->monitor, &about) != 0;
      whole = about.rcMonitor;
    }
    SetThreadDpiAwarenessContext(before);
    if (!is_known) return std::nullopt;
    return Bounds{whole.left, whole.top, whole.right, whole.bottom};
  }

  int32_t failure() const override { return failure_; }

 private:
  // Gives the newest picture to `take` by way of `give`.
  template <typename Picture, typename Way>
  Answer Give(Way give, const std::function<void(const Picture&)>& take) {
    std::exception_ptr from_take;
    const std::function<void(const Picture&)> careful = [&](const Picture& picture) {
      try {
        take(picture);
      } catch (...) {
        from_take = std::current_exception();
        throw;
      }
    };
    try {
      const auto now = Clock::now();
      if (now < paused_until_) return Answer::kUseOrdinary;
      if (now >= look_at_) {
        Look();
        look_at_ = now + kLookEvery;
      }
      if (!display_) return Answer::kUseOrdinary;
      if (session_ && session_->IsStuck()) session_.reset();
      if (!session_) session_ = Start();
      return session_->Next(brightness_, [&](ToSdr& to_sdr, const OnCard& picture) {
        give(to_sdr, picture, careful);
      });
    } catch (...) {
      session_.reset();
      display_.reset();
      look_at_ = {};
      if (from_take) std::rethrow_exception(from_take);
      // For example, the graphics card was reset, or this Windows can't capture this.
      failure_ = winrt::to_hresult();
      paused_until_ = Clock::now();
      paused_until_ += options_.on_every_screen ? Clock::duration(kShortPause) : kPause;
      return Answer::kUseOrdinary;
    }
  }

  void Look() {
    displays_.Refresh();
    auto display = window_ ? displays_.Find(MonitorFromWindow(window_, MONITOR_DEFAULTTONEAREST))
                           : displays_.Find(screen_);
    if (!display ||
        (!display->is_hdr && options_.test_peak == 0 && !options_.on_every_screen)) {
      session_.reset();
      display_.reset();
      return;
    }
    if (display_ && (display_->adapter_id.LowPart != display->adapter_id.LowPart ||
                     display_->adapter_id.HighPart != display->adapter_id.HighPart ||
                     (!window_ && display_->monitor != display->monitor))) {
      session_.reset();
    }
    display_ = display;
    if (!display->is_hdr) {
      // Windows then gives ordinary white as 1, and nothing brighter.
      brightness_ = {80, std::max(options_.test_peak, 80.0f)};
      return;
    }
    // Windows does not always know it. 200 nits is a typical setting.
    const float white = WhiteOf(display->name).value_or(200.0f);
    // Some screens say nothing, or nonsense.
    const float peak = display->peak >= 100 && display->peak <= 10000 ? display->peak : 1000.0f;
    brightness_ = {white, std::max(peak, white * 1.5f)};
  }

  std::unique_ptr<Session> Start() {
    // Keeps Windows' runtime ready on every thread, so it does not matter which one asks.
    static const HRESULT ready = [] {
      CO_MTA_USAGE_COOKIE cookie;
      return CoIncrementMTAUsage(&cookie);
    }();
    check_hresult(ready);
    if (!capture::GraphicsCaptureSession::IsSupported()) throw winrt::hresult_not_implemented();
    const auto interop = winrt::get_activation_factory<capture::GraphicsCaptureItem,
                                                       IGraphicsCaptureItemInterop>();
    capture::GraphicsCaptureItem item{nullptr};
    const auto id = winrt::guid_of<capture::GraphicsCaptureItem>();
    check_hresult(window_ ? interop->CreateForWindow(window_, id, winrt::put_abi(item))
                          : interop->CreateForMonitor(display_->monitor, id, winrt::put_abi(item)));
    return std::make_unique<Session>(item, display_->adapter.Get(), options_);
  }

  const HWND window_;
  const std::wstring screen_;
  const Options options_;
  Displays displays_;
  std::optional<Display> display_;
  Brightness brightness_ = {80, 80};
  std::unique_ptr<Session> session_;
  Clock::time_point look_at_{};
  Clock::time_point paused_until_{};
  int32_t failure_ = 0;
};

}  // namespace

std::unique_ptr<HdrShare> ForWindow(intptr_t window, Options options) {
  return std::make_unique<HdrShareImpl>(reinterpret_cast<HWND>(window), L"", options);
}

std::unique_ptr<HdrShare> ForScreen(int number, Options options) {
  return std::make_unique<HdrShareImpl>(nullptr, ScreenName(number), options);
}

}  // namespace hdr_share
