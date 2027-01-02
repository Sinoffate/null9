// Finds out how many channels the speaker of the call has. A headset that plays one channel,
// as many do over Bluetooth while their microphone is in use, has no left and right.
#pragma once

#include <cstdint>

#ifdef _WIN32

#include "usual_speaker.h"

#include <audioclient.h>

#include <thread>

namespace null9 {

// 0 if it can't be found out. This waits for the system, so not on the app's main thread.
inline int32_t SpeakerChannels() {
  int32_t channels = 0;
  // A thread of its own, because nobody knows whether this one uses COM.
  std::thread([&channels] {
    using Microsoft::WRL::ComPtr;
    if (FAILED(CoInitializeEx(nullptr, COINIT_MULTITHREADED)))
      return;
    {
      std::string id = CurrentSpeaker();
      if (id.empty())
        id = UsualSpeaker();
      wchar_t wide[libwebrtc::RTCAudioDevice::kAdmMaxGuidSize] = {};
      ComPtr<IMMDeviceEnumerator> devices;
      ComPtr<IMMDevice> speaker;
      ComPtr<IAudioClient> client;
      WAVEFORMATEX* format = nullptr;
      if (!id.empty() &&
          MultiByteToWideChar(CP_UTF8, 0, id.c_str(), -1, wide,
                              libwebrtc::RTCAudioDevice::kAdmMaxGuidSize) > 0 &&
          SUCCEEDED(CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr,
                                     CLSCTX_INPROC_SERVER,
                                     IID_PPV_ARGS(&devices))) &&
          SUCCEEDED(devices->GetDevice(wide, &speaker)) &&
          SUCCEEDED(speaker->Activate(__uuidof(IAudioClient),
                                      CLSCTX_INPROC_SERVER, nullptr,
                                      &client)) &&
          SUCCEEDED(client->GetMixFormat(&format))) {
        channels = format->nChannels;
        CoTaskMemFree(format);
      }
    }
    CoUninitialize();
  }).join();
  return channels;
}

}  // namespace null9

#else

#include <pulse/pulseaudio.h>
#include <unistd.h>

#include <algorithm>
#include <cstdlib>
#include <cstring>

namespace null9 {

namespace speaker_channels {

// What plays the call, and where.
struct Look {
  uint32_t speaker = PA_INVALID_INDEX;
  int32_t channels = 0;
  bool is_done = false;
};

inline void OnPlaying(pa_context*, const pa_sink_input_info* info, int end,
                      void* data) {
  auto* look = static_cast<Look*>(data);
  if (end != 0) {
    look->is_done = true;
    return;
  }
  const char* process =
      pa_proplist_gets(info->proplist, PA_PROP_APPLICATION_PROCESS_ID);
  const char* name =
      pa_proplist_gets(info->proplist, PA_PROP_APPLICATION_NAME);
  // The app also plays its own sounds, as another client.
  if (process == nullptr || std::atol(process) != getpid() ||
      name == nullptr || std::strcmp(name, "WEBRTC VoiceEngine") != 0)
    return;
  look->speaker = info->sink;
  look->channels = info->sample_spec.channels;
}

inline void OnSpeaker(pa_context*, const pa_sink_info* info, int end,
                      void* data) {
  auto* look = static_cast<Look*>(data);
  if (end != 0) {
    look->is_done = true;
    return;
  }
  look->channels =
      std::min<int32_t>(look->channels, info->sample_spec.channels);
}

// Waits until `is_done` says so, at most about 2 seconds. False if it took longer or
// the connection is gone.
template <typename Done>
bool WaitFor(pa_mainloop* loop, pa_context* context, Done is_done) {
  for (int i = 0; i < 200; i++) {
    if (!PA_CONTEXT_IS_GOOD(pa_context_get_state(context)))
      return false;
    if (is_done())
      return true;
    if (pa_mainloop_prepare(loop, 10000) < 0 || pa_mainloop_poll(loop) < 0 ||
        pa_mainloop_dispatch(loop) < 0)
      return false;
  }
  return is_done();
}

inline int32_t Ask(pa_mainloop* loop, pa_context* context) {
  if (pa_context_connect(context, nullptr, PA_CONTEXT_NOAUTOSPAWN, nullptr) <
          0 ||
      !WaitFor(loop, context, [context] {
        return pa_context_get_state(context) == PA_CONTEXT_READY;
      }))
    return 0;
  Look look;
  pa_operation* asking =
      pa_context_get_sink_input_info_list(context, OnPlaying, &look);
  if (asking == nullptr)
    return 0;
  bool is_answered = WaitFor(loop, context, [&look] { return look.is_done; });
  pa_operation_cancel(asking);
  pa_operation_unref(asking);
  if (!is_answered || look.speaker == PA_INVALID_INDEX)
    return 0;
  look.is_done = false;
  asking = pa_context_get_sink_info_by_index(context, look.speaker, OnSpeaker,
                                             &look);
  if (asking == nullptr)
    return 0;
  is_answered = WaitFor(loop, context, [&look] { return look.is_done; });
  pa_operation_cancel(asking);
  pa_operation_unref(asking);
  return is_answered ? look.channels : 0;
}

}  // namespace speaker_channels

// 0 if it can't be found out, such as while nothing of a call plays. This waits for the
// system, so not on the app's main thread. PipeWire takes the same calls.
inline int32_t SpeakerChannels() {
  pa_mainloop* loop = pa_mainloop_new();
  if (loop == nullptr)
    return 0;
  int32_t channels = 0;
  pa_context* context = pa_context_new(pa_mainloop_get_api(loop), "Null9");
  if (context != nullptr) {
    channels = speaker_channels::Ask(loop, context);
    pa_context_disconnect(context);
    pa_context_unref(context);
  }
  pa_mainloop_free(loop);
  return channels;
}

}  // namespace null9

#endif  // _WIN32
