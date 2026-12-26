// Puts the Rust half between the microphone and WebRTC's encoder.
//
// flutter_webrtc offers this place only to C++.

#include <cstddef>

#include <flutter_webrtc/flutter_web_r_t_c_plugin.h>

#include "flutter_webrtc.h"
#include "rtc_audio_processing.h"

#ifdef _WIN32
#define EXPORT extern "C" __declspec(dllexport)
#else
#define EXPORT extern "C" __attribute__((visibility("default")))
#endif

namespace {

using ProcessFunction = void (*)(float* sound, size_t length);

class Cleaner : public libwebrtc::RTCAudioProcessing::CustomProcessing {
 public:
  explicit Cleaner(ProcessFunction process) : process_(process) {}

  void Initialize(int sample_rate_hz, int num_channels) override {}

  // Every 10 ms, on WebRTC's sound thread, after echo is removed. num_frames counts the
  // samples of all bands together.
  void Process(int num_bands, int num_frames, int buffer_size,
               float* buffer) override {
    if (num_frames > 0) process_(buffer, static_cast<size_t>(num_frames));
  }

  void Reset(int new_rate) override {}
  void Release() override {}

 private:
  const ProcessFunction process_;
};

}  // namespace

// Call this on the main thread, like everything in flutter_webrtc. Returns false when
// flutter_webrtc is not running.
EXPORT bool voice_cleaner_connect(ProcessFunction process) {
  static bool is_connected = false;
  if (is_connected) return true;
#ifdef _WIN32
  auto* webrtc = FlutterWebRTCPluginSharedInstance();
#else
  auto* webrtc = flutter_webrtc_plugin_get_shared_instance();
#endif
  if (webrtc == nullptr) return false;
  auto processing = webrtc->audio_processing();
  if (processing.get() == nullptr) return false;
  // WebRTC keeps using it until the app ends, so it is never freed or taken away.
  // libwebrtc crashes if it is taken away.
  processing->SetCapturePostProcessing(new Cleaner(process));
  is_connected = true;
  return true;
}
