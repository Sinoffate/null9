#ifndef RUNNER_YOUTUBE_WINDOW_H_
#define RUNNER_YOUTUBE_WINDOW_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <memory>
#include <string>

struct ICoreWebView2;
struct ICoreWebView2Controller;
struct ICoreWebView2Environment;

// Shows the page with YouTube's player over a part of the app's picture, with
// the WebView2 that Windows brings. It keeps nothing on the disk, and only
// YouTube's player opens in it. The other half is
// lib/watch_together/youtube_window.dart, and native/youtube/README.md says
// more.
class YoutubeWindow {
 public:
  YoutubeWindow(flutter::BinaryMessenger* messenger, HWND window, HWND picture);
  ~YoutubeWindow();
  YoutubeWindow(const YoutubeWindow&) = delete;
  YoutubeWindow& operator=(const YoutubeWindow&) = delete;

  // Menus of the player have to know where the app's window is.
  void OnMessage(UINT message);

 private:
  using Result = flutter::MethodResult<flutter::EncodableValue>;

  void OnCall(const flutter::MethodCall<flutter::EncodableValue>& call,
              std::unique_ptr<Result> result);
  void Open(int number, const std::string& page,
            std::unique_ptr<Result> result);
  void OnEnvironment(ICoreWebView2Environment* environment);
  void OnController(ICoreWebView2Controller* controller);
  // Keeps the page to itself. False if a part of that isn't possible.
  bool Restrict();
  void Answer(bool is_open);
  void Tell(const char* method, const std::string& text);
  void Close();

  HWND window_;
  HWND picture_;
  // What the web view lies in. It has the place that the app says.
  HWND frame_ = nullptr;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  std::unique_ptr<Result> opening_;
  // Windows answers later, when this may be closed or another one open.
  int number_ = 0;
  std::shared_ptr<int> life_ = std::make_shared<int>(0);
  std::string page_;
  ICoreWebView2Environment* environment_ = nullptr;
  ICoreWebView2Controller* controller_ = nullptr;
  ICoreWebView2* view_ = nullptr;
};

#endif  // RUNNER_YOUTUBE_WINDOW_H_
