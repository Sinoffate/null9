// Checks which echo removal WebRTC picks on Windows. Needs no sound devices.
//
//   own_echo_removal_test own      as in the app
//   own_echo_removal_test windows  without own_echo_removal.h
//
// The second one shows that own_echo_removal.h is still needed. If it fails after an
// update of flutter_webrtc, WebRTC may no longer use Windows' part, and the header can go.
#include "../own_echo_removal.h"

#include <cstdio>
#include <memory>
#include <mutex>
#include <string>

#include "libwebrtc.h"
#include "rtc_logging.h"
#include "rtc_peerconnection_factory.h"

namespace {

std::mutex mutex;
// What WebRTC does itself. It leaves out what it handed to Windows.
std::string applied;

void OnLog(const libwebrtc::string& message) {
  const std::string text = message.std_string();
  if (text.find("Applied audio processing options") == std::string::npos)
    return;
  std::lock_guard<std::mutex> lock(mutex);
  applied = text;
}

bool HasWindowsPart() {
  IUnknown* part = nullptr;
  const HRESULT result =
      CoCreateInstance(__uuidof(CWMAudioAEC), nullptr, CLSCTX_INPROC_SERVER,
                       __uuidof(IUnknown), reinterpret_cast<void**>(&part));
  if (part != nullptr)
    part->Release();
  return SUCCEEDED(result);
}

}  // namespace

int main(int count, char** arguments) {
  const bool is_own = count == 2 && std::string(arguments[1]) == "own";
  // Like the app's main thread.
  if (FAILED(CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED)))
    return 1;
  if (!HasWindowsPart()) {
    std::puts("This Windows has no echo removal, so there is nothing to check.");
    return 1;
  }

  libwebrtc::LibWebRTCLogging::setLogSink(libwebrtc::Info, OnLog);
  libwebrtc::LibWebRTC::Initialize();
  libwebrtc::scoped_refptr<libwebrtc::RTCPeerConnectionFactory> factory;
  {
    std::unique_ptr<null9::OwnEchoRemoval> own;
    if (is_own)
      own = std::make_unique<null9::OwnEchoRemoval>();
    factory = libwebrtc::LibWebRTC::CreateRTCPeerConnectionFactory();
    factory->Initialize();
  }
  libwebrtc::LibWebRTCLogging::removeLogSink();

  std::lock_guard<std::mutex> lock(mutex);
  std::printf("%s\n", applied.c_str());
  const char* expected = is_own ? "aec: 1" : "aec: 0";
  const bool is_right = applied.find(expected) != std::string::npos;
  // Other programs and later parts of this one can use Windows' part as before.
  const bool is_back = HasWindowsPart();
  std::printf("%s: %s, Windows' part is %s\n", arguments[1],
              is_right ? "as expected" : "WRONG", is_back ? "back" : "GONE");
  std::fflush(stdout);
  // The library's own threads may outlive the factory.
  ExitProcess(is_right && is_back ? 0 : 1);
}
