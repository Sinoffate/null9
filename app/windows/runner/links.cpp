#include "links.h"

#include <flutter/standard_method_codec.h>

namespace {

constexpr char kScheme[] = "null9:";
// No invite is near this long.
constexpr size_t kLongest = 1024;
// Tells our messages from those of other programs.
constexpr ULONG_PTR kKind = 0x6E756C39;

bool IsLink(const std::string& text) {
  return text.size() <= kLongest &&
         _strnicmp(text.c_str(), kScheme, sizeof(kScheme) - 1) == 0;
}

// The file of the program that |process| runs. Empty if that is not to be known.
std::wstring ProgramOf(DWORD process) {
  HANDLE handle =
      OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, process);
  if (!handle) return L"";
  std::wstring path(32768, L'\0');
  DWORD length = static_cast<DWORD>(path.size());
  const BOOL is_known =
      QueryFullProcessImageNameW(handle, 0, path.data(), &length);
  CloseHandle(handle);
  path.resize(is_known ? length : 0);
  return path;
}

}  // namespace

bool Links::OpenOther(const wchar_t* window_class,
                      const std::vector<std::string>& arguments) {
  for (const std::string& argument : arguments) {
    if (!IsLink(argument)) continue;
    const std::wstring own = ProgramOf(GetCurrentProcessId());
    if (own.empty()) return false;
    COPYDATASTRUCT data = {kKind, static_cast<DWORD>(argument.size()),
                           const_cast<char*>(argument.data())};
    HWND window = nullptr;
    while ((window = FindWindowEx(nullptr, window, window_class, nullptr))) {
      DWORD process = 0;
      GetWindowThreadProcessId(window, &process);
      // Other Flutter apps have the same class, and must not get the invite.
      if (_wcsicmp(ProgramOf(process).c_str(), own.c_str()) != 0) continue;
      AllowSetForegroundWindow(process);
      // A copy that hangs must not keep the person from starting a new one.
      DWORD_PTR answer = 0;
      if (SendMessageTimeout(window, WM_COPYDATA, 0,
                             reinterpret_cast<LPARAM>(&data), SMTO_ABORTIFHUNG,
                             2000, &answer) &&
          answer == TRUE) {
        return true;
      }
    }
    return false;
  }
  return false;
}

void Links::Start(flutter::BinaryMessenger* messenger) {
  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "null9/links", &flutter::StandardMethodCodec::GetInstance());
}

std::optional<LRESULT> Links::OnMessage(UINT message, LPARAM lparam) {
  if (message != WM_COPYDATA || !channel_) return std::nullopt;
  const auto* data = reinterpret_cast<const COPYDATASTRUCT*>(lparam);
  if (!data || data->dwData != kKind || !data->lpData ||
      data->cbData > kLongest) {
    return std::nullopt;
  }
  const std::string link(static_cast<const char*>(data->lpData), data->cbData);
  if (!IsLink(link)) return std::nullopt;
  channel_->InvokeMethod("open",
                         std::make_unique<flutter::EncodableValue>(link));
  return TRUE;
}
