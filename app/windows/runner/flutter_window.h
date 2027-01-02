#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>

#include <memory>

#include "edge_window.h"
#include "headset_buttons.h"
#include "links.h"
#include "screen_dot.h"
#include "stream_windows.h"
#include "tray.h"
#include "win32_window.h"
#include "window_frame.h"
#include "window_memory.h"
#include "youtube_window.h"

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  // Lets the app bring its window to the front.
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      window_channel_;

  // The windows with streams. They must be gone before the engine is.
  std::unique_ptr<StreamWindows> stream_windows_;

  // Must be gone before the engine is, too.
  std::unique_ptr<HeadsetButtons> headset_buttons_;
  std::unique_ptr<ScreenDot> screen_dot_;

  // Where people watch videos together.
  std::unique_ptr<YoutubeWindow> youtube_;

  WindowMemory memory_;
  EdgeWindow edge_{memory_};
  Tray tray_;
  WindowFrame frame_;
  Links links_;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
