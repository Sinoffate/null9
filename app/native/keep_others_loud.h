// Keeps Windows from turning other programs down during a call.
//
// WebRTC opens the microphone and the speaker as those of a phone call. While one is open,
// Windows lowers everything else that plays, by 80% unless the person changed that in its
// sound settings. A game would then be quiet for whoever plays it, and for those who hear
// it in a share. This tells Windows that the sounds of this program are no reason for that.
#pragma once

#ifdef _WIN32

// Otherwise windows.h makes macros of min and max, which breaks other headers.
#ifndef NOMINMAX
#define NOMINMAX
#endif
// The three below need it first.
#include <windows.h>

#include <audiopolicy.h>
#include <mmdeviceapi.h>
#include <wrl/client.h>

namespace null9 {

// Windows keeps this for each device, and looks at it when a stream starts. So call it
// before that, and again when there can be other devices. Whatever fails stays as it was.
inline void KeepOthersLoud() {
  using Microsoft::WRL::ComPtr;
  // Only for the comparison of the trial.
  if (GetEnvironmentVariableA("TRIAL_AS_BEFORE", nullptr, 0) != 0)
    return;
  ComPtr<IMMDeviceEnumerator> enumerator;
  ComPtr<IMMDeviceCollection> devices;
  UINT count = 0;
  if (FAILED(CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr,
                              CLSCTX_INPROC_SERVER,
                              IID_PPV_ARGS(&enumerator))) ||
      FAILED(enumerator->EnumAudioEndpoints(eAll, DEVICE_STATE_ACTIVE,
                                            &devices)) ||
      FAILED(devices->GetCount(&count)))
    return;
  for (UINT i = 0; i < count; i++) {
    ComPtr<IMMDevice> device;
    ComPtr<IAudioSessionManager2> manager;
    // The one that WebRTC's streams belong to, because it names no other.
    ComPtr<IAudioSessionControl> session;
    ComPtr<IAudioSessionControl2> control;
    if (SUCCEEDED(devices->Item(i, &device)) &&
        SUCCEEDED(device->Activate(__uuidof(IAudioSessionManager2),
                                   CLSCTX_INPROC_SERVER, nullptr,
                                   &manager)) &&
        SUCCEEDED(manager->GetAudioSessionControl(nullptr, 0, &session)) &&
        SUCCEEDED(session.As(&control)))
      control->SetDuckingPreference(TRUE);
  }
}

}  // namespace null9

#endif  // _WIN32
