// Keeps Windows from turning other programs down during a call.
//
// Left alone, WebRTC asks Windows for "the speaker for communication". While a sound plays
// on what Windows gives for that, Windows lowers all other programs to an eighth, unless the
// person changed that in its sound settings. A game is then too quiet for whoever plays it,
// and for those who hear it in a share. Windows doesn't do so if a program picks the same
// speaker from the list. So this does that, unless the person chose a speaker in the app.
#pragma once

#ifdef _WIN32

// Otherwise windows.h makes macros of min and max, which breaks other headers.
#ifndef NOMINMAX
#define NOMINMAX
#endif
// The two below need it first.
#include <windows.h>

#include <mmdeviceapi.h>
#include <wrl/client.h>

#include <mutex>
#include <string>

#include "rtc_audio_device.h"

namespace null9 {

// Whether the person chose a speaker. From then on, the app looks after it.
inline bool has_chosen_speaker = false;

inline std::mutex current_speaker_mutex;
inline std::string current_speaker;

// The ID of the speaker that the call plays on. Empty before the first one. On any thread.
inline std::string CurrentSpeaker() {
  std::lock_guard<std::mutex> lock(current_speaker_mutex);
  return current_speaker;
}

inline void SetCurrentSpeaker(const std::string& id) {
  std::lock_guard<std::mutex> lock(current_speaker_mutex);
  current_speaker = id;
}

// The ID of the speaker that Windows uses for calls. Empty if there is none.
inline std::string UsualSpeaker() {
  using Microsoft::WRL::ComPtr;
  ComPtr<IMMDeviceEnumerator> devices;
  ComPtr<IMMDevice> speaker;
  LPWSTR id = nullptr;
  if (FAILED(CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr,
                              CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&devices))) ||
      FAILED(devices->GetDefaultAudioEndpoint(eRender, eCommunications,
                                              &speaker)) ||
      FAILED(speaker->GetId(&id)))
    return "";
  char text[libwebrtc::RTCAudioDevice::kAdmMaxGuidSize] = {};
  WideCharToMultiByte(CP_UTF8, 0, id, -1, text, sizeof(text) - 1, nullptr,
                      nullptr);
  CoTaskMemFree(id);
  return text;
}

// Call this before a connection is made, on the app's main thread. The place of a speaker in
// the list changes when others come and go, so it has to be found again.
inline void PickUsualSpeaker(libwebrtc::RTCAudioDevice* devices) {
  static std::string last_id;
  static int last_place = -1;
  if (has_chosen_speaker)
    return;
  const std::string usual = UsualSpeaker();
  if (usual.empty())
    return;
  const int count = devices->PlayoutDevices();
  for (int i = 0; i < count; i++) {
    char name[libwebrtc::RTCAudioDevice::kAdmMaxDeviceNameSize] = {};
    char id[libwebrtc::RTCAudioDevice::kAdmMaxGuidSize] = {};
    if (devices->PlayoutDeviceName(static_cast<uint16_t>(i), name, id) != 0 ||
        usual != id)
      continue;
    // Setting it interrupts what plays.
    if (usual != last_id || i != last_place)
      devices->SetPlayoutDevice(static_cast<uint16_t>(i));
    SetCurrentSpeaker(usual);
    last_id = usual;
    last_place = i;
    return;
  }
}

}  // namespace null9

#endif  // _WIN32
