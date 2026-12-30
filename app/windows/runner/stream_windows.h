#ifndef RUNNER_STREAM_WINDOWS_H_
#define RUNNER_STREAM_WINDOWS_H_

#include <flutter/encodable_value.h>
#include <flutter/flutter_engine.h>
#include <flutter/method_channel.h>

#include <map>
#include <memory>
#include <string>

class StreamWindow;

// Opens windows beside the app's own, each with a further view of the same
// Flutter engine. The other half is lib/stream_windows/window_system.dart.
class StreamWindows {
 public:
  StreamWindows(flutter::FlutterEngine* engine, HWND main_window);

  // Closes them all. The engine must still run.
  ~StreamWindows();

  // For the windows: the person closes one, or it gets or loses the keyboard.
  void OnClosing(int64_t view);
  void OnFocus(int64_t view, bool has_focus);
  // It lies over everything, and the keyboard stays with another program.
  void OnNoInput(int64_t view);

 private:
  // Returns the id of the view, or -1.
  int64_t Open(int64_t engine_id, const std::string& title, bool full_screen,
               bool over_all, bool out_of_captures);
  void Tell(const char* method, flutter::EncodableMap about);

  HWND main_window_;
  std::map<int64_t, std::unique_ptr<StreamWindow>> open_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
};

#endif  // RUNNER_STREAM_WINDOWS_H_
