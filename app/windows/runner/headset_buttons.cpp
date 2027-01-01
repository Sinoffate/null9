#include "headset_buttons.h"

#include <flutter/standard_method_codec.h>
#include <systemmediatransportcontrolsinterop.h>

#include <winrt/Windows.ApplicationModel.Calls.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Media.h>

#include <mutex>
#include <utility>
#include <vector>

namespace calls = winrt::Windows::ApplicationModel::Calls;
namespace media = winrt::Windows::Media;
using flutter::EncodableValue;

namespace {

// Says only that something is in the inbox, because any program can send a
// message to the window.
UINT SignMessage() {
  static const UINT message = RegisterWindowMessageW(L"Null9HeadsetSign");
  return message;
}

// Windows says "not muted" by itself when a call begins, and may repeat what it
// was just told. Neither is a press, and must not open the microphone.
constexpr ULONGLONG kQuietAtStartMs = 1500;
constexpr ULONGLONG kQuietAfterTellingMs = 400;

}  // namespace

struct HeadsetButtons::Inbox {
  enum class Sign { kCall, kPlay, kMute, kUnmute };

  explicit Inbox(HWND window) : window(window) {}

  // From any thread.
  void Add(Sign sign) {
    const std::lock_guard<std::mutex> lock(mutex);
    if (!is_open) return;
    const bool is_count = sign == Sign::kMute || sign == Sign::kUnmute;
    if (is_count && GetTickCount64() < quiet_until) return;
    signs.push_back(sign);
    PostMessageW(window, SignMessage(), 0, 0);
  }

  void BeQuiet(ULONGLONG milliseconds) {
    const std::lock_guard<std::mutex> lock(mutex);
    const ULONGLONG until = GetTickCount64() + milliseconds;
    if (until > quiet_until) quiet_until = until;
  }

  // Whatever still comes from an earlier call is dropped.
  void Close() {
    const std::lock_guard<std::mutex> lock(mutex);
    is_open = false;
    signs.clear();
  }

  std::vector<Sign> Take() {
    const std::lock_guard<std::mutex> lock(mutex);
    return std::exchange(signs, {});
  }

  const HWND window;
  std::mutex mutex;
  bool is_open = true;
  ULONGLONG quiet_until = 0;
  std::vector<Sign> signs;
};

// The call button and the mute button, where Windows has its call control.
class HeadsetButtons::CallButton {
 public:
  explicit CallButton(std::shared_ptr<Inbox> inbox) : inbox_(inbox) {
    inbox->BeQuiet(kQuietAtStartMs);
    try {
      coordinator_ = calls::VoipCallCoordinator::GetDefault();
      if (!coordinator_) return;
      on_mute_ = coordinator_.MuteStateChanged(
          winrt::auto_revoke,
          [inbox](auto&&, const calls::MuteChangeEventArgs& change) {
            inbox->Add(change.Muted() ? Inbox::Sign::kMute
                                      : Inbox::Sign::kUnmute);
          });
      call_ = coordinator_.RequestNewOutgoingCall(
          L"call", L"Null9", L"Null9", calls::VoipPhoneCallMedia::Audio);
      if (!call_) return;
      on_end_ = call_.EndRequested(winrt::auto_revoke, [inbox](auto&&, auto&&) {
        inbox->Add(Inbox::Sign::kCall);
      });
      call_.NotifyCallActive();
    } catch (const winrt::hresult_error&) {
      // Not every Windows has it. The call goes on without the button.
    }
  }

  ~CallButton() {
    on_mute_.revoke();
    on_end_.revoke();
    try {
      if (call_) call_.NotifyCallEnded();
    } catch (const winrt::hresult_error&) {
      // Windows ended it already.
    }
  }

  void Tell(bool is_muted) {
    if (!coordinator_) return;
    inbox_->BeQuiet(kQuietAfterTellingMs);
    try {
      if (is_muted) {
        coordinator_.NotifyMuted();
      } else {
        coordinator_.NotifyUnmuted();
      }
    } catch (const winrt::hresult_error&) {
      // Only the count of Windows is wrong then.
    }
  }

 private:
  std::shared_ptr<Inbox> inbox_;
  calls::VoipCallCoordinator coordinator_{nullptr};
  calls::VoipPhoneCall call_{nullptr};
  calls::VoipCallCoordinator::MuteStateChanged_revoker on_mute_;
  calls::VoipPhoneCall::EndRequested_revoker on_end_;
};

// The play button, in place of the player that would get it.
class HeadsetButtons::PlayButton {
 public:
  explicit PlayButton(std::shared_ptr<Inbox> inbox) {
    try {
      const auto interop =
          winrt::get_activation_factory<media::SystemMediaTransportControls,
                                        ISystemMediaTransportControlsInterop>();
      winrt::check_hresult(interop->GetForWindow(
          inbox->window,
          winrt::guid_of<media::SystemMediaTransportControls>(),
          winrt::put_abi(controls_)));
      on_press_ = controls_.ButtonPressed(
          winrt::auto_revoke,
          [inbox](
              auto&&,
              const media::SystemMediaTransportControlsButtonPressedEventArgs&
                  press) {
            using Button = media::SystemMediaTransportControlsButton;
            if (press.Button() == Button::Play ||
                press.Button() == Button::Pause) {
              inbox->Add(Inbox::Sign::kPlay);
            }
          });
      controls_.IsPlayEnabled(true);
      controls_.IsPauseEnabled(true);
      controls_.IsEnabled(true);
      controls_.PlaybackStatus(media::MediaPlaybackStatus::Playing);
      const auto about = controls_.DisplayUpdater();
      about.Type(media::MediaPlaybackType::Music);
      about.MusicProperties().Title(L"Null9");
      about.Update();
    } catch (const winrt::hresult_error&) {
      // The call goes on without the button.
    }
  }

  ~PlayButton() {
    on_press_.revoke();
    try {
      if (!controls_) return;
      controls_.PlaybackStatus(media::MediaPlaybackStatus::Closed);
      controls_.IsEnabled(false);
    } catch (const winrt::hresult_error&) {
      // Gone already.
    }
  }

 private:
  media::SystemMediaTransportControls controls_{nullptr};
  media::SystemMediaTransportControls::ButtonPressed_revoker on_press_;
};

HeadsetButtons::HeadsetButtons(flutter::BinaryMessenger* messenger, HWND window)
    : channel_(messenger, "null9/headset",
               &flutter::StandardMethodCodec::GetInstance()),
      window_(window) {
  channel_.SetMethodCallHandler(
      [this](const flutter::MethodCall<EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
        if (call.method_name() == "start") {
          Stop();
          inbox_ = std::make_shared<Inbox>(window_);
          call_button_ = std::make_unique<CallButton>(inbox_);
          if (std::get<bool>(*call.arguments())) {
            play_button_ = std::make_unique<PlayButton>(inbox_);
          }
          result->Success();
        } else if (call.method_name() == "stop") {
          Stop();
          result->Success();
        } else if (call.method_name() == "muted") {
          if (call_button_) call_button_->Tell(std::get<bool>(*call.arguments()));
          result->Success();
        } else {
          result->NotImplemented();
        }
      });
}

HeadsetButtons::~HeadsetButtons() {
  channel_.SetMethodCallHandler(nullptr);
  Stop();
}

void HeadsetButtons::Stop() {
  if (inbox_) inbox_->Close();
  call_button_ = nullptr;
  play_button_ = nullptr;
  inbox_ = nullptr;
}

std::optional<LRESULT> HeadsetButtons::OnMessage(UINT message) {
  if (message != SignMessage()) return std::nullopt;
  if (!inbox_) return 0;
  for (const Inbox::Sign sign : inbox_->Take()) {
    switch (sign) {
      case Inbox::Sign::kCall:
        channel_.InvokeMethod("press", std::make_unique<EncodableValue>("call"));
        break;
      case Inbox::Sign::kPlay:
        channel_.InvokeMethod("press", std::make_unique<EncodableValue>("play"));
        break;
      case Inbox::Sign::kMute:
        channel_.InvokeMethod("mute", std::make_unique<EncodableValue>(true));
        break;
      case Inbox::Sign::kUnmute:
        channel_.InvokeMethod("mute", std::make_unique<EncodableValue>(false));
        break;
    }
  }
  return 0;
}
