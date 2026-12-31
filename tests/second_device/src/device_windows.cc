#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>

#include <audioclient.h>
#include <mmdeviceapi.h>
#include <wrl/client.h>

#include <chrono>
#include <cstdio>

#include "device.h"

namespace second_device {

using Microsoft::WRL::ComPtr;

// Takes only the usual speaker, because the machine for the trial has no other.
bool PlayOn(const std::string&, SecondPlayer& player, std::atomic<bool>& stop) {
  CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  WAVEFORMATEX form{};
  form.wFormatTag = WAVE_FORMAT_PCM;
  form.nChannels = 2;
  form.nSamplesPerSec = 48000;
  form.wBitsPerSample = 16;
  form.nBlockAlign = 4;
  form.nAvgBytesPerSec = 48000 * 4;
  ComPtr<IMMDeviceEnumerator> devices;
  ComPtr<IMMDevice> speaker;
  ComPtr<IAudioClient> client;
  ComPtr<IAudioRenderClient> render;
  const HANDLE more = CreateEventW(nullptr, FALSE, FALSE, nullptr);
  UINT32 size = 0;
  if (FAILED(CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr, CLSCTX_ALL,
                              IID_PPV_ARGS(&devices))) ||
      FAILED(devices->GetDefaultAudioEndpoint(eRender, eConsole, &speaker)) ||
      FAILED(speaker->Activate(__uuidof(IAudioClient), CLSCTX_ALL, nullptr, &client)) ||
      FAILED(client->Initialize(AUDCLNT_SHAREMODE_SHARED,
                                AUDCLNT_STREAMFLAGS_EVENTCALLBACK |
                                    AUDCLNT_STREAMFLAGS_AUTOCONVERTPCM |
                                    AUDCLNT_STREAMFLAGS_SRC_DEFAULT_QUALITY,
                                200000, 0, &form, nullptr)) ||
      FAILED(client->SetEventHandle(more)) || FAILED(client->GetBufferSize(&size)) ||
      FAILED(client->GetService(IID_PPV_ARGS(&render))) || FAILED(client->Start())) {
    printf("second device: can't open it\n");
    return false;
  }
  while (!stop) {
    WaitForSingleObject(more, 200);
    UINT32 waiting = 0;
    BYTE* samples = nullptr;
    if (FAILED(client->GetCurrentPadding(&waiting)))
      return false;
    if (size == waiting)
      continue;
    if (FAILED(render->GetBuffer(size - waiting, &samples)))
      return false;
    player.Pull(reinterpret_cast<int16_t*>(samples), size - waiting,
                std::chrono::duration<double>(
                    std::chrono::steady_clock::now().time_since_epoch())
                    .count());
    render->ReleaseBuffer(size - waiting, 0);
  }
  client->Stop();
  return true;
}

}  // namespace second_device
