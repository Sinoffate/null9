// The encoders that Windows itself offers, through Media Foundation.
#include "encoder.h"

#include <codecapi.h>
#include <dxgi.h>
#include <icodecapi.h>
#include <mfapi.h>
#include <mferror.h>
#include <mfidl.h>
#include <mftransform.h>
#include <wrl/client.h>

#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cwchar>
#include <deque>
#include <mutex>
#include <new>
#include <utility>

namespace hw_share {

namespace {

using Microsoft::WRL::ComPtr;
using Clock = std::chrono::steady_clock;

// Pictures that are being drawn or encoded at the same time.
constexpr DWORD kPictures = 6;
// How long to wait for the encoder to ask for a picture. Longer than this, and the next
// picture is there already.
constexpr auto kPatience = std::chrono::milliseconds(12);

int64_t MicrosecondsSince(Clock::time_point start) {
  return std::chrono::duration_cast<std::chrono::microseconds>(Clock::now() - start).count();
}

// Media Foundation stays ready until the program ends.
void StartMediaFoundation() {
  static const HRESULT started = MFStartup(MF_VERSION, MFSTARTUP_LITE);
  Check(started, "MFStartup");
}

// Where the next start code is, or the end.
size_t NextUnit(const std::vector<uint8_t>& data, size_t from) {
  for (size_t at = from; at + 3 < data.size(); ++at) {
    if (data[at] == 0 && data[at + 1] == 0 && data[at + 2] == 1) return at + 3;
  }
  return data.size();
}

bool HasParameterSets(const std::vector<uint8_t>& data, Format format) {
  // Encoders of AV1 have to put their sequence header into each key frame. The test looks.
  if (format == Format::kAv1) return true;
  const bool is_h265 = format == Format::kH265;
  // Only H.265 has a set for the whole video.
  bool has_video = !is_h265;
  bool has_sequence = false;
  bool has_picture = false;
  for (size_t at = NextUnit(data, 0); at < data.size(); at = NextUnit(data, at)) {
    const int kind = is_h265 ? data[at] >> 1 & 63 : data[at] & 31;
    has_video |= is_h265 && kind == 32;
    has_sequence |= kind == (is_h265 ? 33 : 7);
    has_picture |= kind == (is_h265 ? 34 : 8);
  }
  return has_video && has_sequence && has_picture;
}

const GUID& TypeOf(Format format) {
  switch (format) {
    case Format::kH265:
      return MFVideoFormat_HEVC;
    case Format::kAv1:
      return MFVideoFormat_AV1;
    default:
      return MFVideoFormat_H264;
  }
}

// The better ones make a sharper picture from the same number of bits.
std::vector<UINT32> ProfilesOf(Format format) {
  if (format == Format::kH265) return {eAVEncH265VProfile_Main_420_8};
  if (format == Format::kAv1) return {eAVEncAV1VProfile_Main_420_8};
  return {eAVEncH264VProfile_High, eAVEncH264VProfile_Main, eAVEncH264VProfile_Base};
}

ComPtr<IMFMediaType> MakeType(const GUID& format, const Wanted& wanted) {
  ComPtr<IMFMediaType> type;
  Check(MFCreateMediaType(&type), "MFCreateMediaType");
  Check(type->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video), "major type");
  Check(type->SetGUID(MF_MT_SUBTYPE, format), "subtype");
  Check(MFSetAttributeSize(type.Get(), MF_MT_FRAME_SIZE, wanted.width, wanted.height), "size");
  Check(MFSetAttributeRatio(type.Get(), MF_MT_FRAME_RATE, wanted.frame_rate, 1), "frame rate");
  Check(MFSetAttributeRatio(type.Get(), MF_MT_PIXEL_ASPECT_RATIO, 1, 1), "aspect ratio");
  Check(type->SetUINT32(MF_MT_INTERLACE_MODE, MFVideoInterlace_Progressive), "interlacing");
  // What the shaders make, and what the viewers' side expects.
  Check(type->SetUINT32(MF_MT_YUV_MATRIX, MFVideoTransferMatrix_BT601), "matrix");
  Check(type->SetUINT32(MF_MT_VIDEO_NOMINAL_RANGE, MFNominalRange_16_235), "range");
  return type;
}

// What the encoder's threads and ours share. The encoder's events can still arrive after the
// EncoderImpl is gone, so they keep this alive.
class Work : public IMFAsyncCallback {
 public:
  Work(ComPtr<IMFTransform> transform, Format format, bool is_async)
      : transform_(std::move(transform)), format_(format), is_async_(is_async) {
    if (is_async_) Check(transform_.As(&events_), "event generator");
  }

  void Listen() {
    if (is_async_) Check(events_->BeginGetEvent(this, nullptr), "BeginGetEvent");
  }

  // The encoder holds on to us, and we to it, so somebody has to let go.
  void Close() {
    {
      const std::lock_guard lock(mutex_);
      is_closed_ = true;
    }
    transform_->ProcessMessage(MFT_MESSAGE_COMMAND_FLUSH, 0);
    ComPtr<IMFShutdown> shutdown;
    if (SUCCEEDED(transform_.As(&shutdown))) shutdown->Shutdown();
  }

  // Whether the encoder takes a picture now.
  bool WaitUntilWanted() {
    if (!is_async_) return true;
    std::unique_lock lock(mutex_);
    changed_.wait_for(lock, kPatience, [this] { return wanted_ > 0 || failure_.code; });
    ThrowFailure();
    return wanted_ > 0;
  }

  void Send(IMFSample* sample) {
    {
      const std::lock_guard lock(mutex_);
      ThrowFailure();
      if (is_async_) --wanted_;
      sent_.push_back(Clock::now());
    }
    Check(transform_->ProcessInput(0, sample, 0), "ProcessInput");
    if (!is_async_) {
      while (Receive()) {
      }
    }
  }

  bool Take(Frame* frame, std::chrono::microseconds patience) {
    std::unique_lock lock(mutex_);
    changed_.wait_for(lock, patience, [this] { return !done_.empty() || failure_.code; });
    if (done_.empty()) {
      ThrowFailure();
      return false;
    }
    *frame = std::move(done_.front());
    done_.pop_front();
    return true;
  }

  // IMFAsyncCallback
  HRESULT STDMETHODCALLTYPE GetParameters(DWORD*, DWORD*) override { return E_NOTIMPL; }

  HRESULT STDMETHODCALLTYPE Invoke(IMFAsyncResult* result) override {
    try {
      ComPtr<IMFMediaEvent> event;
      const HRESULT ended = events_->EndGetEvent(result, &event);
      if (IsClosed()) return S_OK;
      Check(ended, "EndGetEvent");
      MediaEventType type = MEUnknown;
      Check(event->GetType(&type), "event type");
      if (type == METransformNeedInput) {
        const std::lock_guard lock(mutex_);
        ++wanted_;
        changed_.notify_all();
      } else if (type == METransformHaveOutput) {
        Receive();
      } else if (type == MEError) {
        HRESULT status = E_FAIL;
        event->GetStatus(&status);
        Check(FAILED(status) ? status : E_FAIL, "encoder");
      }
      Check(events_->BeginGetEvent(this, nullptr), "BeginGetEvent");
    } catch (const Failure& failure) {
      Fail(failure);
    } catch (const std::bad_alloc&) {
      Fail({E_OUTOFMEMORY, "copying a frame"});
    }
    return S_OK;
  }

  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID id, void** object) override {
    if (id != __uuidof(IUnknown) && id != __uuidof(IMFAsyncCallback)) {
      *object = nullptr;
      return E_NOINTERFACE;
    }
    *object = static_cast<IMFAsyncCallback*>(this);
    AddRef();
    return S_OK;
  }
  ULONG STDMETHODCALLTYPE AddRef() override { return ++references_; }
  ULONG STDMETHODCALLTYPE Release() override {
    const ULONG left = --references_;
    if (left == 0) delete this;
    return left;
  }

 private:
  virtual ~Work() = default;

  bool IsClosed() {
    const std::lock_guard lock(mutex_);
    return is_closed_;
  }

  void Fail(const Failure& failure) {
    const std::lock_guard lock(mutex_);
    if (!is_closed_ && !failure_.code) failure_ = failure;
    changed_.notify_all();
  }

  // The caller holds the lock.
  void ThrowFailure() const {
    if (failure_.code) throw failure_;
  }

  // Gets one encoded frame. False if there is none.
  bool Receive() {
    MFT_OUTPUT_STREAM_INFO info = {};
    Check(transform_->GetOutputStreamInfo(0, &info), "GetOutputStreamInfo");
    MFT_OUTPUT_DATA_BUFFER output = {};
    ComPtr<IMFSample> sample;
    if (!(info.dwFlags &
          (MFT_OUTPUT_STREAM_PROVIDES_SAMPLES | MFT_OUTPUT_STREAM_CAN_PROVIDE_SAMPLES))) {
      ComPtr<IMFMediaBuffer> buffer;
      Check(MFCreateSample(&sample), "MFCreateSample");
      Check(MFCreateMemoryBuffer(info.cbSize, &buffer), "MFCreateMemoryBuffer");
      Check(sample->AddBuffer(buffer.Get()), "AddBuffer");
      output.pSample = sample.Get();
    }
    DWORD status = 0;
    const HRESULT got = transform_->ProcessOutput(0, 1, &output, &status);
    if (output.pEvents) output.pEvents->Release();
    // A sample that the encoder made is ours to release.
    if (!sample) sample.Attach(output.pSample);
    if (got == MF_E_TRANSFORM_NEED_MORE_INPUT) return false;
    if (got == MF_E_TRANSFORM_STREAM_CHANGE) {
      ComPtr<IMFMediaType> type;
      Check(transform_->GetOutputAvailableType(0, 0, &type), "GetOutputAvailableType");
      Check(transform_->SetOutputType(0, type.Get(), 0), "SetOutputType");
      return !is_async_;
    }
    Check(got, "ProcessOutput");
    if (!sample) throw Failure{E_UNEXPECTED, "ProcessOutput gave nothing"};

    Frame frame;
    LONGLONG time = 0;
    Check(sample->GetSampleTime(&time), "GetSampleTime");
    frame.time_us = time / 10;
    frame.is_key = MFGetAttributeUINT32(sample.Get(), MFSampleExtension_CleanPoint, 0) != 0;
    ComPtr<IMFMediaBuffer> buffer;
    Check(sample->ConvertToContiguousBuffer(&buffer), "ConvertToContiguousBuffer");
    BYTE* bytes = nullptr;
    DWORD length = 0;
    Check(buffer->Lock(&bytes, nullptr, &length), "Lock");
    try {
      frame.data.assign(bytes, bytes + length);
    } catch (...) {
      buffer->Unlock();
      throw;
    }
    buffer->Unlock();
    if (frame.is_key && !HasParameterSets(frame.data, format_)) AddParameterSets(&frame.data);

    const std::lock_guard lock(mutex_);
    frame.took_us = 0;
    if (!sent_.empty()) {
      frame.took_us = MicrosecondsSince(sent_.front());
      sent_.pop_front();
    }
    done_.push_back(std::move(frame));
    changed_.notify_all();
    return true;
  }

  // Some encoders only tell them on the side.
  void AddParameterSets(std::vector<uint8_t>* data) {
    ComPtr<IMFMediaType> type;
    Check(transform_->GetOutputCurrentType(0, &type), "GetOutputCurrentType");
    UINT32 length = 0;
    Check(type->GetBlobSize(MF_MT_MPEG_SEQUENCE_HEADER, &length), "sequence header");
    std::vector<uint8_t> sets(length);
    Check(type->GetBlob(MF_MT_MPEG_SEQUENCE_HEADER, sets.data(), length, nullptr),
          "sequence header");
    data->insert(data->begin(), sets.begin(), sets.end());
  }

  std::atomic<ULONG> references_{1};
  const ComPtr<IMFTransform> transform_;
  const Format format_;
  const bool is_async_;
  ComPtr<IMFMediaEventGenerator> events_;

  std::mutex mutex_;
  std::condition_variable changed_;
  bool is_closed_ = false;
  // How many pictures the encoder has asked for.
  int wanted_ = 0;
  Failure failure_ = {};
  std::deque<Clock::time_point> sent_;
  std::deque<Frame> done_;
};

class EncoderImpl : public Encoder {
 public:
  EncoderImpl(ComPtr<IMFTransform> transform, std::wstring name, ID3D11Device* device,
              const Wanted& wanted, bool is_on_card)
      : transform_(std::move(transform)), name_(std::move(name)), frame_rate_(wanted.frame_rate) {
    ComPtr<IMFAttributes> attributes;
    if (is_on_card) {
      Check(transform_->GetAttributes(&attributes), "GetAttributes");
      Check(attributes->SetUINT32(MF_TRANSFORM_ASYNC_UNLOCK, TRUE), "unlock");
    }
    UINT reset_token = 0;
    Check(MFCreateDXGIDeviceManager(&reset_token, &manager_), "MFCreateDXGIDeviceManager");
    Check(manager_->ResetDevice(device, reset_token), "ResetDevice");
    if (is_on_card) {
      Check(transform_->ProcessMessage(MFT_MESSAGE_SET_D3D_MANAGER,
                                       reinterpret_cast<ULONG_PTR>(manager_.Get())),
            "graphics card");
    }
    Configure(wanted);
    MakeAllocator(wanted);

    work_.Attach(new Work(transform_, wanted.format, is_on_card));
    try {
      work_->Listen();
      Check(transform_->ProcessMessage(MFT_MESSAGE_NOTIFY_BEGIN_STREAMING, 0), "begin");
      Check(transform_->ProcessMessage(MFT_MESSAGE_NOTIFY_START_OF_STREAM, 0), "start");
    } catch (...) {
      work_->Close();
      throw;
    }
  }

  ~EncoderImpl() override {
    work_->Close();
    if (allocator_) allocator_->UninitializeSampleAllocator();
  }

  ID3D11Texture2D* Target() override {
    if (!work_->WaitUntilWanted()) return nullptr;
    sample_.Reset();
    const HRESULT got = allocator_->AllocateSample(&sample_);
    if (got == MF_E_SAMPLEALLOCATOR_EMPTY) return nullptr;
    Check(got, "AllocateSample");
    ComPtr<IMFMediaBuffer> buffer;
    ComPtr<IMFDXGIBuffer> dxgi;
    Check(sample_->GetBufferByIndex(0, &buffer), "GetBufferByIndex");
    Check(buffer.As(&dxgi), "texture of the sample");
    UINT index = 0;
    Check(dxgi->GetSubresourceIndex(&index), "GetSubresourceIndex");
    if (index != 0) throw Failure{E_UNEXPECTED, "texture array"};
    Check(dxgi->GetResource(__uuidof(ID3D11Texture2D),
                            reinterpret_cast<void**>(texture_.ReleaseAndGetAddressOf())),
          "GetResource");
    // It holds no bytes until somebody says how many.
    DWORD length = 0;
    Check(buffer->GetMaxLength(&length), "GetMaxLength");
    Check(buffer->SetCurrentLength(length), "SetCurrentLength");
    return texture_.Get();
  }

  void Send(int64_t time_us, bool is_key) override {
    if (!sample_) throw Failure{E_UNEXPECTED, "Send without Target"};
    Check(sample_->SetSampleTime(time_us * 10), "SetSampleTime");
    Check(sample_->SetSampleDuration(10'000'000 / frame_rate_), "SetSampleDuration");
    if (is_key) Check(Set(CODECAPI_AVEncVideoForceKeyFrame, 1), "key frame");
    work_->Send(sample_.Get());
    // The encoder keeps it for as long as it needs it. Then the allocator uses it again.
    sample_.Reset();
    texture_.Reset();
  }

  bool Take(Frame* frame, std::chrono::microseconds patience) override {
    return work_->Take(frame, patience);
  }

  bool SetBitrate(int kbps) override {
    return SUCCEEDED(Set(CODECAPI_AVEncCommonMeanBitRate, static_cast<ULONG>(kbps) * 1000));
  }

  const std::wstring& name() const override { return name_; }

 private:
  HRESULT Set(const GUID& what, ULONG value) {
    VARIANT variant = {};
    variant.vt = VT_UI4;
    variant.ulVal = value;
    return codec_->SetValue(&what, &variant);
  }

  void Configure(const Wanted& wanted) {
    Check(transform_.As(&codec_), "ICodecAPI");
    // Encoders differ in which of these they know. The test checks what matters: one frame
    // out for each one in, at about the right bitrate, and key frames only when asked.
    Set(CODECAPI_AVEncCommonRateControlMode, eAVEncCommonRateControlMode_CBR);
    Set(CODECAPI_AVEncCommonMeanBitRate, static_cast<ULONG>(wanted.kbps) * 1000);
    Set(CODECAPI_AVEncMPVDefaultBPictureCount, 0);
    // Key frames are large. WebRTC asks for one when a viewer needs it.
    Set(CODECAPI_AVEncMPVGOPSize, 0x7fffffff);
    VARIANT yes = {};
    yes.vt = VT_BOOL;
    yes.boolVal = VARIANT_TRUE;
    codec_->SetValue(&CODECAPI_AVLowLatencyMode, &yes);

    const auto encoded = MakeType(TypeOf(wanted.format), wanted);
    Check(encoded->SetUINT32(MF_MT_AVG_BITRATE, static_cast<UINT32>(wanted.kbps) * 1000),
          "bitrate");
    HRESULT set = E_FAIL;
    for (const UINT32 profile : ProfilesOf(wanted.format)) {
      Check(encoded->SetUINT32(MF_MT_MPEG2_PROFILE, profile), "profile");
      set = transform_->SetOutputType(0, encoded.Get(), 0);
      if (SUCCEEDED(set)) break;
    }
    Check(set, "SetOutputType");
    drawn_ = MakeType(MFVideoFormat_NV12, wanted);
    Check(transform_->SetInputType(0, drawn_.Get(), 0), "SetInputType");
  }

  void MakeAllocator(const Wanted&) {
    Check(MFCreateVideoSampleAllocatorEx(__uuidof(IMFVideoSampleAllocatorEx),
                                         reinterpret_cast<void**>(
                                             allocator_.ReleaseAndGetAddressOf())),
          "MFCreateVideoSampleAllocatorEx");
    Check(allocator_->SetDirectXManager(manager_.Get()), "SetDirectXManager");
    ComPtr<IMFAttributes> attributes;
    Check(MFCreateAttributes(&attributes, 2), "MFCreateAttributes");
    Check(attributes->SetUINT32(MF_SA_D3D11_BINDFLAGS, D3D11_BIND_RENDER_TARGET), "bind flags");
    Check(attributes->SetUINT32(MF_SA_D3D11_USAGE, D3D11_USAGE_DEFAULT), "usage");
    Check(allocator_->InitializeSampleAllocatorEx(1, kPictures, attributes.Get(), drawn_.Get()),
          "InitializeSampleAllocatorEx");
  }

  const ComPtr<IMFTransform> transform_;
  const std::wstring name_;
  const int frame_rate_;
  ComPtr<IMFDXGIDeviceManager> manager_;
  ComPtr<ICodecAPI> codec_;
  ComPtr<IMFMediaType> drawn_;
  ComPtr<IMFVideoSampleAllocatorEx> allocator_;
  ComPtr<Work> work_;
  ComPtr<IMFSample> sample_;
  ComPtr<ID3D11Texture2D> texture_;
};

std::wstring Text(IMFAttributes* attributes, const GUID& key) {
  WCHAR* text = nullptr;
  UINT32 length = 0;
  if (FAILED(attributes->GetAllocatedString(key, &text, &length))) return L"";
  std::wstring result(text, length);
  CoTaskMemFree(text);
  return result;
}

// The encoders for this format that Windows knows, best first.
std::vector<ComPtr<IMFActivate>> List(Format format, UINT32 flags) {
  MFT_REGISTER_TYPE_INFO from = {MFMediaType_Video, MFVideoFormat_NV12};
  MFT_REGISTER_TYPE_INFO to = {MFMediaType_Video, TypeOf(format)};
  IMFActivate** found = nullptr;
  UINT32 count = 0;
  Check(MFTEnumEx(MFT_CATEGORY_VIDEO_ENCODER, flags | MFT_ENUM_FLAG_SORTANDFILTER, &from, &to,
                  &found, &count),
        "MFTEnumEx");
  std::vector<ComPtr<IMFActivate>> result(count);
  for (UINT32 i = 0; i < count; ++i) result[i].Attach(found[i]);
  CoTaskMemFree(found);
  return result;
}

// How Media Foundation names the maker of the card, such as VEN_10DE.
std::wstring MakerOf(ID3D11Device* device) {
  ComPtr<IDXGIDevice> dxgi;
  ComPtr<IDXGIAdapter> adapter;
  DXGI_ADAPTER_DESC about = {};
  Check(device->QueryInterface(IID_PPV_ARGS(&dxgi)), "IDXGIDevice");
  Check(dxgi->GetAdapter(&adapter), "GetAdapter");
  Check(adapter->GetDesc(&about), "GetDesc");
  wchar_t maker[16];
  swprintf(maker, 16, L"VEN_%04X", about.VendorId);
  return maker;
}

std::unique_ptr<Encoder> Open(IMFActivate* activate, ID3D11Device* device, const Wanted& wanted,
                              bool is_on_card) {
  ComPtr<IMFTransform> transform;
  Check(activate->ActivateObject(IID_PPV_ARGS(&transform)), "ActivateObject");
  return std::make_unique<EncoderImpl>(transform, Text(activate, MFT_FRIENDLY_NAME_Attribute),
                                       device, wanted, is_on_card);
}

}  // namespace

std::unique_ptr<Encoder> OpenMediaFoundation(ID3D11Device* device, const Wanted& wanted,
                                             Failure* failure) {
  *failure = {};
  try {
    StartMediaFoundation();
    const auto maker = MakerOf(device);
    for (const auto& activate : List(wanted.format, MFT_ENUM_FLAG_HARDWARE)) {
      // On a laptop with two cards, the other card's encoder can't read our pictures.
      if (Text(activate.Get(), MFT_ENUM_HARDWARE_VENDOR_ID_Attribute) != maker) continue;
      try {
        return Open(activate.Get(), device, wanted, true);
      } catch (const Failure& problem) {
        *failure = problem;
        activate->ShutdownObject();
      }
    }
  } catch (const Failure& problem) {
    *failure = problem;
  }
  return nullptr;
}

std::unique_ptr<Encoder> OpenOnProcessor(ID3D11Device* device, const Wanted& wanted) {
  StartMediaFoundation();
  if (wanted.format != Format::kH264) throw Failure{E_NOTIMPL, "only H.264 on the processor"};
  const auto found = List(wanted.format, MFT_ENUM_FLAG_SYNCMFT);
  if (found.empty()) throw Failure{MF_E_TOPO_CODEC_NOT_FOUND, "no encoder in Windows"};
  return Open(found.front().Get(), device, wanted, false);
}

}  // namespace hw_share
