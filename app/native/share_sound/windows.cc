// Records through Windows' "process loopback", which can take the sound of one program, or
// all but that of one program. Windows 10 has it from version 2004 on.
#include <windows.h>

#include <audioclient.h>
#include <audioclientactivationparams.h>
#include <mmdeviceapi.h>
#include <tlhelp32.h>
#include <wrl/client.h>
#include <wrl/implements.h>

#include <future>
#include <map>

#include "mixer.h"

namespace share_sound {

namespace {

using Microsoft::WRL::ClassicCom;
using Microsoft::WRL::ComPtr;
using Microsoft::WRL::FtmBase;
using Microsoft::WRL::RuntimeClass;
using Microsoft::WRL::RuntimeClassFlags;

class Handle {
 public:
  explicit Handle(HANDLE handle) : handle_(handle) {}
  ~Handle() {
    if (is_open())
      CloseHandle(handle_);
  }
  Handle(const Handle&) = delete;
  Handle& operator=(const Handle&) = delete;
  bool is_open() const {
    return handle_ != nullptr && handle_ != INVALID_HANDLE_VALUE;
  }
  HANDLE get() const { return handle_; }

 private:
  const HANDLE handle_;
};

// Windows says here that the recorder is ready. FtmBase, because it does so on a thread of
// its own.
class Ready : public RuntimeClass<RuntimeClassFlags<ClassicCom>, FtmBase,
                                  IActivateAudioInterfaceCompletionHandler> {
 public:
  HRESULT STDMETHODCALLTYPE
  ActivateCompleted(IActivateAudioInterfaceAsyncOperation*) override {
    SetEvent(event_.get());
    return S_OK;
  }
  bool Wait() {
    return event_.is_open() &&
           WaitForSingleObject(event_.get(), 5000) == WAIT_OBJECT_0;
  }

 private:
  Handle event_{CreateEventW(nullptr, TRUE, FALSE, nullptr)};
};

HRESULT Open(uint32_t process, bool is_only, HANDLE has_sound,
             ComPtr<IAudioClient>* client,
             ComPtr<IAudioCaptureClient>* recorder) {
  AUDIOCLIENT_ACTIVATION_PARAMS choice = {};
  choice.ActivationType = AUDIOCLIENT_ACTIVATION_TYPE_PROCESS_LOOPBACK;
  choice.ProcessLoopbackParams.TargetProcessId = process;
  choice.ProcessLoopbackParams.ProcessLoopbackMode =
      is_only ? PROCESS_LOOPBACK_MODE_INCLUDE_TARGET_PROCESS_TREE
              : PROCESS_LOOPBACK_MODE_EXCLUDE_TARGET_PROCESS_TREE;
  PROPVARIANT parameters = {};
  parameters.vt = VT_BLOB;
  parameters.blob.cbSize = sizeof(choice);
  parameters.blob.pBlobData = reinterpret_cast<BYTE*>(&choice);

  const ComPtr<Ready> ready = Microsoft::WRL::Make<Ready>();
  if (ready == nullptr)
    return E_OUTOFMEMORY;
  ComPtr<IActivateAudioInterfaceAsyncOperation> operation;
  HRESULT result = ActivateAudioInterfaceAsync(
      VIRTUAL_AUDIO_DEVICE_PROCESS_LOOPBACK, __uuidof(IAudioClient),
      &parameters, ready.Get(), &operation);
  if (FAILED(result))
    return result;
  if (!ready->Wait())
    return E_FAIL;
  ComPtr<IUnknown> made;
  HRESULT outcome = E_FAIL;
  result = operation->GetActivateResult(&outcome, &made);
  if (FAILED(result) || FAILED(outcome))
    return FAILED(result) ? result : outcome;
  if (FAILED(result = made.As(client)))
    return result;

  WAVEFORMATEX format = {};
  format.wFormatTag = WAVE_FORMAT_PCM;
  format.nChannels = kChannels;
  format.nSamplesPerSec = kRate;
  format.wBitsPerSample = 16;
  format.nBlockAlign = kChannels * sizeof(int16_t);
  format.nAvgBytesPerSec = kRate * format.nBlockAlign;
  // 20 ms, in units of 100 ns.
  constexpr REFERENCE_TIME kBuffer = 200000;
  result = (*client)->Initialize(
      AUDCLNT_SHAREMODE_SHARED,
      AUDCLNT_STREAMFLAGS_LOOPBACK | AUDCLNT_STREAMFLAGS_EVENTCALLBACK |
          AUDCLNT_STREAMFLAGS_AUTOCONVERTPCM |
          AUDCLNT_STREAMFLAGS_SRC_DEFAULT_QUALITY,
      kBuffer, 0, &format, nullptr);
  if (FAILED(result))
    return result;
  if (FAILED(result = (*client)->SetEventHandle(has_sound)))
    return result;
  if (FAILED(result = (*client)->GetService(IID_PPV_ARGS(
                 recorder->ReleaseAndGetAddressOf())))) {
    return result;
  }
  return (*client)->Start();
}

class LoopbackSound : public ShareSound {
 public:
  LoopbackSound(Take take, uint32_t process, bool is_only)
      : process_(process), is_only_(is_only), mixer_(std::move(take)) {}

  ~LoopbackSound() override {
    if (!thread_.joinable())
      return;
    SetEvent(stop_.get());
    thread_.join();
  }

  bool Start() {
    if (!stop_.is_open() || !has_sound_.is_open())
      return false;
    std::promise<bool> started;
    std::future<bool> is_started = started.get_future();
    thread_ = std::thread([this, &started] { Run(&started); });
    return is_started.get();
  }

 private:
  void Run(std::promise<bool>* started) {
    const HRESULT com = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    bool is_first = true;
    do {
      ComPtr<IAudioClient> client;
      ComPtr<IAudioCaptureClient> recorder;
      const bool is_open = SUCCEEDED(Open(process_, is_only_, has_sound_.get(),
                                          &client, &recorder));
      if (is_first) {
        is_first = false;
        // It is gone once this has run.
        started->set_value(is_open);
        if (!is_open)
          break;
      }
      if (is_open) {
        Record(recorder.Get());
        client->Stop();
      }
      // The sound system can restart. Then try again until the share ends.
    } while (WaitForSingleObject(stop_.get(), 1000) == WAIT_TIMEOUT);
    if (SUCCEEDED(com))
      CoUninitialize();
  }

  void Record(IAudioCaptureClient* recorder) {
    const HANDLE events[] = {stop_.get(), has_sound_.get()};
    while (WaitForMultipleObjects(2, events, FALSE, INFINITE) ==
           WAIT_OBJECT_0 + 1) {
      UINT32 length = 0;
      HRESULT result;
      while (SUCCEEDED(result = recorder->GetNextPacketSize(&length)) &&
             length > 0) {
        BYTE* sound = nullptr;
        DWORD flags = 0;
        result =
            recorder->GetBuffer(&sound, &length, &flags, nullptr, nullptr);
        if (FAILED(result))
          break;
        if ((flags & AUDCLNT_BUFFERFLAGS_SILENT) != 0) {
          silence_.assign(length * kChannels, 0);
          mixer_.Push(0, silence_.data(), length);
        } else {
          mixer_.Push(0, reinterpret_cast<const int16_t*>(sound), length);
        }
        recorder->ReleaseBuffer(length);
      }
      if (FAILED(result))
        return;
    }
  }

  const uint32_t process_;
  const bool is_only_;
  const Handle stop_{CreateEventW(nullptr, TRUE, FALSE, nullptr)};
  const Handle has_sound_{CreateEventW(nullptr, FALSE, FALSE, nullptr)};
  std::vector<int16_t> silence_;
  Mixer mixer_;
  std::thread thread_;
};

// Whether Windows could count `process` as part of `program`. A program can have ended and
// its number gone to another one, so this can say yes too often, but never too seldom.
bool IsPartOf(uint32_t process, uint32_t program) {
  const Handle list(CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0));
  if (!list.is_open())
    return true;
  std::map<uint32_t, uint32_t> parents;
  PROCESSENTRY32W entry = {};
  entry.dwSize = sizeof(entry);
  for (BOOL has = Process32FirstW(list.get(), &entry); has;
       has = Process32NextW(list.get(), &entry)) {
    parents[entry.th32ProcessID] = entry.th32ParentProcessID;
  }
  for (int i = 0; i < 100 && process != 0; i++) {
    if (process == program)
      return true;
    const auto parent = parents.find(process);
    process = parent == parents.end() ? 0 : parent->second;
  }
  return false;
}

Answer Start(std::unique_ptr<LoopbackSound> sound,
             std::unique_ptr<ShareSound>* started) {
  if (!sound->Start())
    return Answer::kFailed;
  *started = std::move(sound);
  return Answer::kStarted;
}

struct Search {
  DWORD frame;
  DWORD found;
};

BOOL CALLBACK FindOther(HWND window, LPARAM data) {
  auto* search = reinterpret_cast<Search*>(data);
  DWORD process = 0;
  GetWindowThreadProcessId(window, &process);
  if (process == 0 || process == search->frame)
    return TRUE;
  search->found = process;
  return FALSE;
}

}  // namespace

Answer StartAll(Take take, std::unique_ptr<ShareSound>* started,
                uint32_t except) {
  return Start(std::make_unique<LoopbackSound>(std::move(take), except, false),
               started);
}

Answer StartProgram(uint32_t process, Take take,
                    std::unique_ptr<ShareSound>* started) {
  if (IsPartOf(OwnProcess(), process))
    return Answer::kIsOurs;
  return Start(std::make_unique<LoopbackSound>(std::move(take), process, true),
               started);
}

uint32_t ProgramOf(uint64_t window) {
  const HWND handle = reinterpret_cast<HWND>(static_cast<uintptr_t>(window));
  DWORD process = 0;
  if (GetWindowThreadProcessId(handle, &process) == 0)
    return 0;
  // Apps from Microsoft's store sit in a window of another program, which has no sound.
  wchar_t name[64] = {};
  GetClassNameW(handle, name, 64);
  if (wcscmp(name, L"ApplicationFrameWindow") == 0) {
    Search search = {process, 0};
    EnumChildWindows(handle, FindOther, reinterpret_cast<LPARAM>(&search));
    return search.found;
  }
  return process;
}

uint32_t OwnProcess() {
  return GetCurrentProcessId();
}

}  // namespace share_sound
