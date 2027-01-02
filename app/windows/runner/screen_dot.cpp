#include "screen_dot.h"

#include <flutter/standard_method_codec.h>

#include <memory>
#include <string>

using flutter::EncodableMap;
using flutter::EncodableValue;

namespace {

std::wstring Wide(const std::string& text) {
  const int length = static_cast<int>(text.size());
  const int size =
      MultiByteToWideChar(CP_UTF8, 0, text.data(), length, nullptr, 0);
  std::wstring wide(size, L'\0');
  MultiByteToWideChar(CP_UTF8, 0, text.data(), length, wide.data(), size);
  return wide;
}

}  // namespace

ScreenDot::ScreenDot(flutter::BinaryMessenger* messenger)
    : channel_(messenger, "null9/screen_dot",
               &flutter::StandardMethodCodec::GetInstance()) {
  channel_.SetMethodCallHandler(
      [this](const flutter::MethodCall<EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
        if (call.method_name() == "show") {
          const auto& about = std::get<EncodableMap>(*call.arguments());
          const auto get = [&about](const char* name) -> const EncodableValue& {
            return about.at(EncodableValue(name));
          };
          const ScreenDotWindow::Target target = {
              get("id").LongValue(), std::get<bool>(get("isWindow"))};
          result->Success(EncodableValue(window_.Show(
              target, std::get<double>(get("x")), std::get<double>(get("y")),
              std::get<bool>(get("isPressed")),
              Wide(std::get<std::string>(get("name"))))));
        } else if (call.method_name() == "hide") {
          window_.Hide();
          result->Success();
        } else {
          result->NotImplemented();
        }
      });
}

ScreenDot::~ScreenDot() { channel_.SetMethodCallHandler(nullptr); }
