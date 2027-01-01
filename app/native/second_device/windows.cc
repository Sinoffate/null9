// Plays through WASAPI, in the mode that shares the speaker with other programs.
#include <windows.h>

#include <audioclient.h>
#include <mmdeviceapi.h>
#include <wrl/client.h>

#include <memory>

#include "output.h"

namespace second_device {

namespace {

using Microsoft::WRL::ComPtr;

class WindowsOutput : public Output {
 public:
  ~WindowsOutput() override {
    if (client_)
      client_->Stop();
    render_.Reset();
    client_.Reset();
    if (more_ != nullptr)
      CloseHandle(more_);
    if (has_com_)
      CoUninitialize();
  }

  bool Open(const std::string& id) {
    has_com_ = SUCCEEDED(CoInitializeEx(nullptr, COINIT_MULTITHREADED));
    const int length = MultiByteToWideChar(CP_UTF8, 0, id.c_str(), -1, nullptr, 0);
    std::wstring wide(static_cast<size_t>(length), L'\0');
    MultiByteToWideChar(CP_UTF8, 0, id.c_str(), -1, wide.data(), length);
    WAVEFORMATEX form{};
    form.wFormatTag = WAVE_FORMAT_PCM;
    form.nChannels = 2;
    form.nSamplesPerSec = 48000;
    form.wBitsPerSample = 16;
    form.nBlockAlign = 4;
    form.nAvgBytesPerSec = 48000 * 4;
    ComPtr<IMMDeviceEnumerator> devices;
    ComPtr<IMMDevice> speaker;
    more_ = CreateEventW(nullptr, FALSE, FALSE, nullptr);
    return more_ != nullptr &&
           SUCCEEDED(CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr,
                                      CLSCTX_ALL, IID_PPV_ARGS(&devices))) &&
           SUCCEEDED(devices->GetDevice(wide.c_str(), &speaker)) &&
           SUCCEEDED(speaker->Activate(__uuidof(IAudioClient), CLSCTX_ALL, nullptr,
                                       &client_)) &&
           SUCCEEDED(client_->Initialize(
               AUDCLNT_SHAREMODE_SHARED,
               AUDCLNT_STREAMFLAGS_EVENTCALLBACK | AUDCLNT_STREAMFLAGS_AUTOCONVERTPCM |
                   AUDCLNT_STREAMFLAGS_SRC_DEFAULT_QUALITY,
               200000, 0, &form, nullptr)) &&
           SUCCEEDED(client_->SetEventHandle(more_)) &&
           SUCCEEDED(client_->GetBufferSize(&size_)) &&
           SUCCEEDED(client_->GetService(IID_PPV_ARGS(&render_))) &&
           SUCCEEDED(client_->Start());
  }

  bool Play(const std::function<void(int16_t*, size_t)>& fill) override {
    // Also looks when nothing asked, so that a speaker that is gone is noticed.
    WaitForSingleObject(more_, 200);
    UINT32 waiting = 0;
    if (FAILED(client_->GetCurrentPadding(&waiting)))
      return false;
    const UINT32 frames = size_ - waiting;
    if (frames == 0)
      return true;
    BYTE* samples = nullptr;
    if (FAILED(render_->GetBuffer(frames, &samples)))
      return false;
    fill(reinterpret_cast<int16_t*>(samples), frames);
    return SUCCEEDED(render_->ReleaseBuffer(frames, 0));
  }

  double LateMs() override {
    REFERENCE_TIME late = 0;
    UINT32 waiting = 0;
    if (FAILED(client_->GetStreamLatency(&late)) ||
        FAILED(client_->GetCurrentPadding(&waiting)))
      return 0;
    return static_cast<double>(late) / 10000 + static_cast<double>(waiting) / 48;
  }

 private:
  bool has_com_ = false;
  HANDLE more_ = nullptr;
  UINT32 size_ = 0;
  ComPtr<IAudioClient> client_;
  ComPtr<IAudioRenderClient> render_;
};

}  // namespace

Output* Open(const std::string& id) {
  // Before other work, as WebRTC does for its own speaker.
  SetThreadPriority(GetCurrentThread(), THREAD_PRIORITY_TIME_CRITICAL);
  auto output = std::make_unique<WindowsOutput>();
  return output->Open(id) ? output.release() : nullptr;
}

}  // namespace second_device
