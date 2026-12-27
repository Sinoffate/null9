// NVIDIA's own encoder, for its presets. It is a part of the driver.
#include <wrl/client.h>

#include <array>
#include <chrono>
#include <condition_variable>
#include <cwchar>
#include <deque>
#include <iterator>
#include <mutex>
#include <string>
#include <thread>
#include <utility>

#include "encoder.h"
#include "nvEncodeAPI.h"

namespace hw_share {

namespace {

using Microsoft::WRL::ComPtr;
using Clock = std::chrono::steady_clock;

constexpr UINT kNvidia = 0x10DE;
// NVIDIA asks for at least four.
constexpr int kPictures = 6;
// How long one picture may take before we give up on the encoder.
constexpr DWORD kLongestMs = 2000;

const GUID* const kPresets[] = {&NV_ENC_PRESET_P1_GUID, &NV_ENC_PRESET_P2_GUID,
                                &NV_ENC_PRESET_P3_GUID, &NV_ENC_PRESET_P4_GUID,
                                &NV_ENC_PRESET_P5_GUID, &NV_ENC_PRESET_P6_GUID,
                                &NV_ENC_PRESET_P7_GUID};

// NVIDIA's codes, in a form that Windows' own never have.
void CheckNv(NVENCSTATUS status, const char* where) {
  if (status == NV_ENC_SUCCESS) return;
  throw Failure{MAKE_HRESULT(1, FACILITY_ITF, 0x200 + status), where};
}

void CheckWindows(bool worked, const char* where) {
  if (!worked) throw Failure{HRESULT_FROM_WIN32(GetLastError()), where};
}

// The driver's functions, or nullptr if there is no NVIDIA driver or it is too old. They stay
// loaded until the program ends.
const NV_ENCODE_API_FUNCTION_LIST* Functions() {
  static NV_ENCODE_API_FUNCTION_LIST list = {NV_ENCODE_API_FUNCTION_LIST_VER};
  static const bool is_there = [] {
    // Only from Windows' own folder, never from ours or the current one.
    const HMODULE library =
        LoadLibraryExW(L"nvEncodeAPI64.dll", nullptr, LOAD_LIBRARY_SEARCH_SYSTEM32);
    if (!library) return false;
    using Version = NVENCSTATUS(NVENCAPI*)(uint32_t*);
    using Create = NVENCSTATUS(NVENCAPI*)(NV_ENCODE_API_FUNCTION_LIST*);
    const auto version = reinterpret_cast<Version>(
        reinterpret_cast<void*>(GetProcAddress(library, "NvEncodeAPIGetMaxSupportedVersion")));
    const auto create = reinterpret_cast<Create>(
        reinterpret_cast<void*>(GetProcAddress(library, "NvEncodeAPICreateInstance")));
    uint32_t newest = 0;
    return version && create && version(&newest) == NV_ENC_SUCCESS &&
           newest >= (NVENCAPI_MAJOR_VERSION << 4 | NVENCAPI_MINOR_VERSION) &&
           create(&list) == NV_ENC_SUCCESS;
  }();
  return is_there ? &list : nullptr;
}

bool IsOnNvidia(ID3D11Device* device) {
  ComPtr<IDXGIDevice> dxgi;
  ComPtr<IDXGIAdapter> adapter;
  DXGI_ADAPTER_DESC about = {};
  Check(device->QueryInterface(IID_PPV_ARGS(&dxgi)), "IDXGIDevice");
  Check(dxgi->GetAdapter(&adapter), "GetAdapter");
  Check(adapter->GetDesc(&about), "GetDesc");
  return about.VendorId == kNvidia;
}

class Nvenc : public Encoder {
 public:
  Nvenc(const NV_ENCODE_API_FUNCTION_LIST& nv, ID3D11Device* device, const Wanted& wanted,
        const NvencSettings& chosen)
      : nv_(nv),
        name_(L"NVIDIA NVENC, preset P" + std::to_wstring(chosen.preset)),
        chosen_(chosen) {
    NV_ENC_OPEN_ENCODE_SESSION_EX_PARAMS session = {NV_ENC_OPEN_ENCODE_SESSION_EX_PARAMS_VER};
    session.device = device;
    session.deviceType = NV_ENC_DEVICE_TYPE_DIRECTX;
    session.apiVersion = NVENCAPI_VERSION;
    const auto opened = nv_.nvEncOpenEncodeSessionEx(&session, &encoder_);
    try {
      CheckNv(opened, "NvEncOpenEncodeSessionEx");
      Configure(wanted);
      MakeSlots(device, wanted);
      waiter_ = std::thread([this] { WaitForFrames(); });
    } catch (...) {
      Close();
      throw;
    }
  }

  ~Nvenc() override { Close(); }

  ID3D11Texture2D* Target() override {
    const std::lock_guard lock(mutex_);
    ThrowFailure();
    if (busy_ == kPictures) return nullptr;
    return slots_[next_].texture.Get();
  }

  void Send(int64_t time_us, bool is_key) override {
    // It is not busy, so the waiter leaves it alone.
    Slot& slot = slots_[next_];
    NV_ENC_MAP_INPUT_RESOURCE map = {NV_ENC_MAP_INPUT_RESOURCE_VER};
    map.registeredResource = slot.registered;
    CheckNv(nv_.nvEncMapInputResource(encoder_, &map), "NvEncMapInputResource");
    slot.mapped = map.mappedResource;
    slot.time_us = time_us;
    slot.sent = Clock::now();

    NV_ENC_PIC_PARAMS picture = {NV_ENC_PIC_PARAMS_VER};
    picture.inputWidth = settings_.encodeWidth;
    picture.inputHeight = settings_.encodeHeight;
    picture.inputBuffer = slot.mapped;
    picture.bufferFmt = map.mappedBufferFmt;
    picture.pictureStruct = NV_ENC_PIC_STRUCT_FRAME;
    picture.inputTimeStamp = static_cast<uint64_t>(time_us);
    picture.outputBitstream = slot.output;
    picture.completionEvent = slot.done;
    if (is_key) picture.encodePicFlags = NV_ENC_PIC_FLAG_FORCEIDR | NV_ENC_PIC_FLAG_OUTPUT_SPSPPS;
    CheckNv(nv_.nvEncEncodePicture(encoder_, &picture), "NvEncEncodePicture");

    const std::lock_guard lock(mutex_);
    next_ = (next_ + 1) % kPictures;
    ++busy_;
    changed_.notify_all();
  }

  bool Take(Frame* frame) override {
    const std::lock_guard lock(mutex_);
    if (done_.empty()) {
      ThrowFailure();
      return false;
    }
    *frame = std::move(done_.front());
    done_.pop_front();
    return true;
  }

  bool SetBitrate(int kbps) override {
    SetRate(kbps);
    NV_ENC_RECONFIGURE_PARAMS change = {NV_ENC_RECONFIGURE_PARAMS_VER};
    change.reInitEncodeParams = settings_;
    return nv_.nvEncReconfigureEncoder(encoder_, &change) == NV_ENC_SUCCESS;
  }

  const std::wstring& name() const override { return name_; }

 private:
  // One picture on its way through the encoder.
  struct Slot {
    ComPtr<ID3D11Texture2D> texture;
    NV_ENC_REGISTERED_PTR registered = nullptr;
    NV_ENC_INPUT_PTR mapped = nullptr;
    NV_ENC_OUTPUT_PTR output = nullptr;
    HANDLE done = nullptr;
    bool is_event_known = false;
    int64_t time_us = 0;
    Clock::time_point sent;
  };

  void SetRate(int kbps) {
    auto& rate = config_.rcParams;
    rate.averageBitRate = static_cast<uint32_t>(kbps) * 1000;
    rate.maxBitRate = rate.averageBitRate;
    rate.vbvBufferSize = rate.averageBitRate / settings_.frameRateNum * chosen_.frames_in_buffer;
    rate.vbvInitialDelay = rate.vbvBufferSize;
  }

  void Configure(const Wanted& wanted) {
    const GUID& preset = *kPresets[chosen_.preset - kFastestPreset];
    const auto tuning = chosen_.is_for_quality ? NV_ENC_TUNING_INFO_HIGH_QUALITY
                                               : NV_ENC_TUNING_INFO_LOW_LATENCY;
    NV_ENC_PRESET_CONFIG found = {NV_ENC_PRESET_CONFIG_VER, {NV_ENC_CONFIG_VER}};
    CheckNv(nv_.nvEncGetEncodePresetConfigEx(encoder_, NV_ENC_CODEC_H264_GUID, preset,
                                             tuning, &found),
            "NvEncGetEncodePresetConfigEx");
    config_ = found.presetCfg;
    const auto& theirs = config_.encodeCodecConfig.h264Config;
    swprintf(about_preset_, std::size(about_preset_),
             L"look %d, smooth %d, still %d, ahead %d, P every %d, references %d, transform %d, "
             L"entropy %d",
             static_cast<int>(config_.rcParams.multiPass), config_.rcParams.enableAQ,
             config_.rcParams.enableTemporalAQ, config_.rcParams.enableLookahead,
             config_.frameIntervalP, theirs.maxNumRefFrames,
             static_cast<int>(theirs.adaptiveTransformMode),
             static_cast<int>(theirs.entropyCodingMode));
    name_ += L" (" + std::wstring(about_preset_) + L")";

    settings_.version = NV_ENC_INITIALIZE_PARAMS_VER;
    settings_.encodeGUID = NV_ENC_CODEC_H264_GUID;
    settings_.presetGUID = preset;
    settings_.tuningInfo = tuning;
    settings_.encodeWidth = settings_.darWidth = settings_.maxEncodeWidth = wanted.width;
    settings_.encodeHeight = settings_.darHeight = settings_.maxEncodeHeight = wanted.height;
    settings_.frameRateNum = wanted.frame_rate;
    settings_.frameRateDen = 1;
    settings_.enablePTD = 1;
    settings_.enableEncodeAsync = 1;
    settings_.encodeConfig = &config_;

    // As NVIDIA recommends for sending games with a low delay.
    config_.profileGUID = NV_ENC_H264_PROFILE_HIGH_GUID;
    config_.gopLength = NVENC_INFINITE_GOPLENGTH;
    config_.frameIntervalP = 1;
    config_.rcParams.rateControlMode = NV_ENC_PARAMS_RC_CBR;
    constexpr NV_ENC_MULTI_PASS kLooks[] = {
        NV_ENC_MULTI_PASS_DISABLED, NV_ENC_MULTI_PASS_DISABLED,
        NV_ENC_TWO_PASS_QUARTER_RESOLUTION, NV_ENC_TWO_PASS_FULL_RESOLUTION};
    if (chosen_.look != Look::kOfPreset) {
      config_.rcParams.multiPass = kLooks[static_cast<int>(chosen_.look)];
    }
    config_.rcParams.enableAQ = chosen_.favors_smooth_parts;
    config_.rcParams.enableTemporalAQ = chosen_.favors_still_parts;
    config_.rcParams.enableLookahead = 0;
    config_.rcParams.zeroReorderDelay = 1;
    SetRate(wanted.kbps);
    auto& h264 = config_.encodeCodecConfig.h264Config;
    h264.idrPeriod = NVENC_INFINITE_GOPLENGTH;
    h264.repeatSPSPPS = 1;
    if (chosen_.references) h264.maxNumRefFrames = chosen_.references;
    h264.useBFramesAsRef = NV_ENC_BFRAME_REF_MODE_DISABLED;
    // What the shaders make, and what the viewers' side expects.
    auto& about = h264.h264VUIParameters;
    about.videoSignalTypePresentFlag = 1;
    about.videoFormat = NV_ENC_VUI_VIDEO_FORMAT_UNSPECIFIED;
    about.videoFullRangeFlag = 0;
    about.colourDescriptionPresentFlag = 1;
    about.colourPrimaries = NV_ENC_VUI_COLOR_PRIMARIES_BT709;
    about.transferCharacteristics = NV_ENC_VUI_TRANSFER_CHARACTERISTIC_BT709;
    about.colourMatrix = NV_ENC_VUI_MATRIX_COEFFS_SMPTE170M;

    CheckNv(nv_.nvEncInitializeEncoder(encoder_, &settings_), "NvEncInitializeEncoder");
  }

  void MakeSlots(ID3D11Device* device, const Wanted& wanted) {
    for (Slot& slot : slots_) {
      D3D11_TEXTURE2D_DESC about = {};
      about.Width = wanted.width;
      about.Height = wanted.height;
      about.MipLevels = about.ArraySize = about.SampleDesc.Count = 1;
      about.Format = DXGI_FORMAT_NV12;
      about.BindFlags = D3D11_BIND_RENDER_TARGET;
      Check(device->CreateTexture2D(&about, nullptr, &slot.texture), "CreateTexture2D");

      NV_ENC_REGISTER_RESOURCE resource = {NV_ENC_REGISTER_RESOURCE_VER};
      resource.resourceType = NV_ENC_INPUT_RESOURCE_TYPE_DIRECTX;
      resource.resourceToRegister = slot.texture.Get();
      resource.width = wanted.width;
      resource.height = wanted.height;
      resource.bufferFormat = NV_ENC_BUFFER_FORMAT_NV12;
      resource.bufferUsage = NV_ENC_INPUT_IMAGE;
      CheckNv(nv_.nvEncRegisterResource(encoder_, &resource), "NvEncRegisterResource");
      slot.registered = resource.registeredResource;

      NV_ENC_CREATE_BITSTREAM_BUFFER output = {NV_ENC_CREATE_BITSTREAM_BUFFER_VER};
      CheckNv(nv_.nvEncCreateBitstreamBuffer(encoder_, &output), "NvEncCreateBitstreamBuffer");
      slot.output = output.bitstreamBuffer;

      slot.done = CreateEventW(nullptr, FALSE, FALSE, nullptr);
      CheckWindows(slot.done, "CreateEvent");
      NV_ENC_EVENT_PARAMS event = {NV_ENC_EVENT_PARAMS_VER};
      event.completionEvent = slot.done;
      CheckNv(nv_.nvEncRegisterAsyncEvent(encoder_, &event), "NvEncRegisterAsyncEvent");
      slot.is_event_known = true;
    }
  }

  // Runs on a thread of its own, so that drawing never waits for the encoder.
  void WaitForFrames() {
    try {
      for (int at = 0;; at = (at + 1) % kPictures) {
        {
          std::unique_lock lock(mutex_);
          changed_.wait(lock, [this] { return busy_ > 0 || is_closing_; });
          // What was sent is still finished, because the encoder is using it.
          if (busy_ == 0) return;
        }
        Slot& slot = slots_[at];
        if (WaitForSingleObject(slot.done, kLongestMs) != WAIT_OBJECT_0) {
          throw Failure{HRESULT_FROM_WIN32(WAIT_TIMEOUT), "waiting for NVENC"};
        }
        Frame frame = Read(slot);
        const std::lock_guard lock(mutex_);
        done_.push_back(std::move(frame));
        --busy_;
      }
    } catch (const Failure& failure) {
      const std::lock_guard lock(mutex_);
      failure_ = failure;
    } catch (const std::bad_alloc&) {
      const std::lock_guard lock(mutex_);
      failure_ = {E_OUTOFMEMORY, "copying a frame"};
    }
  }

  Frame Read(Slot& slot) {
    NV_ENC_LOCK_BITSTREAM locked = {NV_ENC_LOCK_BITSTREAM_VER};
    locked.outputBitstream = slot.output;
    CheckNv(nv_.nvEncLockBitstream(encoder_, &locked), "NvEncLockBitstream");
    Frame frame;
    const auto* const bytes = static_cast<const uint8_t*>(locked.bitstreamBufferPtr);
    try {
      frame.data.assign(bytes, bytes + locked.bitstreamSizeInBytes);
    } catch (...) {
      nv_.nvEncUnlockBitstream(encoder_, slot.output);
      throw;
    }
    frame.is_key = locked.pictureType == NV_ENC_PIC_TYPE_IDR;
    CheckNv(nv_.nvEncUnlockBitstream(encoder_, slot.output), "NvEncUnlockBitstream");
    CheckNv(nv_.nvEncUnmapInputResource(encoder_, slot.mapped), "NvEncUnmapInputResource");
    slot.mapped = nullptr;
    frame.time_us = slot.time_us;
    frame.took_us =
        std::chrono::duration_cast<std::chrono::microseconds>(Clock::now() - slot.sent).count();
    return frame;
  }

  // The caller holds the lock.
  void ThrowFailure() const {
    if (failure_.code) throw failure_;
  }

  void Close() {
    if (waiter_.joinable()) {
      {
        const std::lock_guard lock(mutex_);
        is_closing_ = true;
        changed_.notify_all();
      }
      waiter_.join();
    }
    for (Slot& slot : slots_) {
      if (slot.mapped) nv_.nvEncUnmapInputResource(encoder_, slot.mapped);
      if (slot.registered) nv_.nvEncUnregisterResource(encoder_, slot.registered);
      if (slot.output) nv_.nvEncDestroyBitstreamBuffer(encoder_, slot.output);
      if (slot.is_event_known) {
        NV_ENC_EVENT_PARAMS event = {NV_ENC_EVENT_PARAMS_VER};
        event.completionEvent = slot.done;
        nv_.nvEncUnregisterAsyncEvent(encoder_, &event);
      }
      if (slot.done) CloseHandle(slot.done);
    }
    // NVIDIA asks for this even when opening it failed.
    if (encoder_) nv_.nvEncDestroyEncoder(encoder_);
  }

  const NV_ENCODE_API_FUNCTION_LIST& nv_;
  std::wstring name_;
  wchar_t about_preset_[160] = {};
  const NvencSettings chosen_;
  void* encoder_ = nullptr;
  NV_ENC_CONFIG config_ = {};
  NV_ENC_INITIALIZE_PARAMS settings_ = {};
  std::array<Slot, kPictures> slots_;
  // Only the thread that sends uses this.
  int next_ = 0;

  std::mutex mutex_;
  std::condition_variable changed_;
  int busy_ = 0;
  bool is_closing_ = false;
  Failure failure_ = {};
  std::deque<Frame> done_;
  std::thread waiter_;
};

}  // namespace

std::unique_ptr<Encoder> OpenNvenc(ID3D11Device* device, const Wanted& wanted,
                                   const NvencSettings& settings, Failure* failure) {
  *failure = {};
  try {
    if (settings.preset < kFastestPreset || settings.preset > kBestPreset) {
      throw Failure{E_INVALIDARG, "preset"};
    }
    if (!IsOnNvidia(device)) return nullptr;
    const auto* const functions = Functions();
    if (!functions) throw Failure{HRESULT_FROM_WIN32(ERROR_OLD_WIN_VERSION), "NVIDIA's driver"};
    return std::make_unique<Nvenc>(*functions, device, wanted, settings);
  } catch (const Failure& problem) {
    *failure = problem;
  }
  return nullptr;
}

}  // namespace hw_share
