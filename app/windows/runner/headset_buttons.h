#ifndef RUNNER_HEADSET_BUTTONS_H_
#define RUNNER_HEADSET_BUTTONS_H_

#include <windows.h>

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>

#include <memory>
#include <optional>

// Passes on the buttons of a headset while the app asks for them. The app
// decides what they do. The other half is lib/headset/headset_system.dart.
//
// The call button comes through the call control of Windows, which Windows 11
// has. The play button comes the way it reaches a music player. Windows learns
// that Null9 is in a call, and nothing about whom with.
class HeadsetButtons {
 public:
  HeadsetButtons(flutter::BinaryMessenger* messenger, HWND window);
  ~HeadsetButtons();

  HeadsetButtons(const HeadsetButtons&) = delete;
  HeadsetButtons& operator=(const HeadsetButtons&) = delete;

  // Must see every message of the window.
  std::optional<LRESULT> OnMessage(UINT message);

 private:
  class CallButton;
  class PlayButton;
  struct Inbox;

  void Stop();

  flutter::MethodChannel<flutter::EncodableValue> channel_;
  HWND window_;
  std::unique_ptr<CallButton> call_button_;
  std::unique_ptr<PlayButton> play_button_;

  // What came from the threads of Windows.
  std::shared_ptr<Inbox> inbox_;
};

#endif  // RUNNER_HEADSET_BUTTONS_H_
