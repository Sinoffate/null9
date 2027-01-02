#include "flutter_window.h"

#include <flutter/standard_method_codec.h>

#include <optional>

#include "flutter/generated_plugin_registrant.h"

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  memory_.Restore(GetHandle());
  tray_.Start(GetHandle());
  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  window_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "null9/window",
          &flutter::StandardMethodCodec::GetInstance());
  window_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        using flutter::EncodableMap;
        using flutter::EncodableValue;
        if (call.method_name() == "raise") {
          // A notification was clicked.
          tray_.Open();
          result->Success();
        } else if (call.method_name() == "flash") {
          // Someone poked the person. This ends when the window comes to the
          // front.
          if (GetForegroundWindow() != GetHandle()) {
            FLASHWINFO flash = {sizeof(flash)};
            flash.hwnd = GetHandle();
            flash.dwFlags = FLASHW_ALL | FLASHW_TIMERNOFG;
            FlashWindowEx(&flash);
          }
          result->Success();
        } else if (call.method_name() == "setTray") {
          const auto& about = std::get<EncodableMap>(*call.arguments());
          tray_.Set(std::get<bool>(about.at(EncodableValue("minimizes"))),
                    std::get<bool>(about.at(EncodableValue("closes"))));
          result->Success();
        } else if (call.method_name() == "setTrayCamera") {
          if (std::get<bool>(*call.arguments())) {
            tray_.SetCamera([this] {
              if (window_channel_) {
                window_channel_->InvokeMethod("stopCamera", nullptr);
              }
            });
          } else {
            tray_.SetCamera(nullptr);
          }
          result->Success();
        } else if (call.method_name() == "traySupport") {
          result->Success(EncodableValue(EncodableMap{
              {EncodableValue("canClose"), EncodableValue(true)},
              {EncodableValue("canMinimize"), EncodableValue(true)},
          }));
        } else if (call.method_name() == "setEdge") {
          const auto& about = std::get<EncodableMap>(*call.arguments());
          const auto number = [&about](const char* name) {
            return std::get<int32_t>(about.at(EncodableValue(name)));
          };
          EdgePlace place;
          place.is_left = std::get<bool>(about.at(EncodableValue("isLeft")));
          place.takes_keys =
              std::get<bool>(about.at(EncodableValue("takesKeys")));
          place.width = number("width");
          place.bar_width = number("barWidth");
          place.panel_height = number("panelHeight");
          edge_.Set(GetHandle(), place);
          result->Success(EncodableValue(true));
        } else if (call.method_name() == "endEdge") {
          edge_.End(GetHandle());
          result->Success();
        } else {
          result->NotImplemented();
        }
      });
  links_.Start(flutter_controller_->engine()->messenger());
  stream_windows_ = std::make_unique<StreamWindows>(
      flutter_controller_->engine(), GetHandle());
  headset_buttons_ = std::make_unique<HeadsetButtons>(
      flutter_controller_->engine()->messenger(), GetHandle());
  screen_dot_ =
      std::make_unique<ScreenDot>(flutter_controller_->engine()->messenger());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());
  youtube_ = std::make_unique<YoutubeWindow>(
      flutter_controller_->engine()->messenger(), GetHandle(),
      flutter_controller_->view()->GetNativeWindow());
  frame_.Start(GetHandle(), flutter_controller_->view()->GetNativeWindow(),
               flutter_controller_->engine()->messenger());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show(edge_.is_on() ? SW_SHOWNOACTIVATE : memory_.show_command());
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  frame_.Stop();
  tray_.Stop();
  youtube_ = nullptr;
  headset_buttons_ = nullptr;
  screen_dot_ = nullptr;
  links_.Stop();
  stream_windows_ = nullptr;
  window_channel_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  memory_.OnMessage(hwnd, message, wparam);
  if (youtube_) youtube_->OnMessage(message);
  if (std::optional<LRESULT> result = edge_.OnMessage(hwnd, message, wparam)) {
    return *result;
  }
  if (std::optional<LRESULT> result = links_.OnMessage(message, lparam)) {
    tray_.Open();
    return *result;
  }
  if (std::optional<LRESULT> result = tray_.OnMessage(message, wparam, lparam)) {
    return *result;
  }
  if (std::optional<LRESULT> result =
          frame_.OnMessage(message, wparam, lparam)) {
    return *result;
  }

  if (headset_buttons_) {
    if (std::optional<LRESULT> result = headset_buttons_->OnMessage(message)) {
      return *result;
    }
  }

  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
