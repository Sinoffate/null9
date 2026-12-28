#include "decoder.h"

#include <d3d11_4.h>

#include <codecapi.h>
#include <dxgi1_6.h>
#include <mfapi.h>
#include <mferror.h>
#include <mftransform.h>
#include <strmif.h>
#include <wmcodecdsp.h>
#include <wrl/client.h>

#include <cstring>
#include <string>

#include "failure.h"

namespace hw_watch {

namespace {

using Microsoft::WRL::ComPtr;

// Without the registry, so that nothing else can step in as the decoder.
ComPtr<IMFTransform> MakeTransform() {
  static const HMODULE library =
      LoadLibraryExW(L"msmpeg2vdec.dll", nullptr, LOAD_LIBRARY_SEARCH_SYSTEM32);
  if (!library) throw Failure{HRESULT_FROM_WIN32(GetLastError()), "loading the decoder"};
  using GetClass = HRESULT(STDAPICALLTYPE*)(REFCLSID, REFIID, void**);
  // Through void*, or the compiler warns of the other kind of function.
  const auto get_class = reinterpret_cast<GetClass>(
      reinterpret_cast<void*>(GetProcAddress(library, "DllGetClassObject")));
  if (!get_class) throw Failure{E_NOINTERFACE, "loading the decoder"};
  ComPtr<IClassFactory> factory;
  Check(get_class(CLSID_CMSH264DecoderMFT, IID_PPV_ARGS(&factory)), "finding the decoder");
  ComPtr<IMFTransform> transform;
  Check(factory->CreateInstance(nullptr, IID_PPV_ARGS(&transform)), "making the decoder");
  return transform;
}

bool CanDecode(ID3D11Device* device, int width, int height) {
  ComPtr<ID3D11VideoDevice> video;
  if (FAILED(device->QueryInterface(IID_PPV_ARGS(&video)))) return false;
  BOOL is_known = FALSE;
  if (FAILED(video->CheckVideoDecoderFormat(&D3D11_DECODER_PROFILE_H264_VLD_NOFGT,
                                            DXGI_FORMAT_NV12, &is_known)) ||
      !is_known) {
    return false;
  }
  D3D11_VIDEO_DECODER_DESC about = {};
  about.Guid = D3D11_DECODER_PROFILE_H264_VLD_NOFGT;
  about.SampleWidth = static_cast<UINT>(width);
  about.SampleHeight = static_cast<UINT>(height);
  about.OutputFormat = DXGI_FORMAT_NV12;
  UINT ways = 0;
  return SUCCEEDED(video->GetVideoDecoderConfigCount(&about, &ways)) && ways > 0;
}

ComPtr<ID3D11Device> FindCard() {
  ComPtr<IDXGIFactory1> factory;
  Check(CreateDXGIFactory1(IID_PPV_ARGS(&factory)), "CreateDXGIFactory1");
  ComPtr<IDXGIAdapter1> adapter;
  for (UINT i = 0; factory->EnumAdapters1(i, adapter.ReleaseAndGetAddressOf()) == S_OK; ++i) {
    DXGI_ADAPTER_DESC1 about = {};
    if (FAILED(adapter->GetDesc1(&about)) || about.Flags & DXGI_ADAPTER_FLAG_SOFTWARE) continue;
    ComPtr<ID3D11Device> device;
    if (FAILED(D3D11CreateDevice(adapter.Get(), D3D_DRIVER_TYPE_UNKNOWN, nullptr,
                                 D3D11_CREATE_DEVICE_VIDEO_SUPPORT, nullptr, 0,
                                 D3D11_SDK_VERSION, &device, nullptr, nullptr))) {
      continue;
    }
    ComPtr<ID3D11Multithread> threads;
    if (!CanDecode(device.Get(), 1920, 1088) || FAILED(device.As(&threads))) continue;
    // The decoder has threads of its own.
    threads->SetMultithreadProtected(TRUE);
    return device;
  }
  throw Failure{DXGI_ERROR_NOT_FOUND, "finding a graphics card"};
}

class DecoderImpl : public Decoder {
 public:
  explicit DecoderImpl(Where where) {
    Check(MFStartup(MF_VERSION, MFSTARTUP_LITE), "MFStartup");
    // Now, because loading it for the first time can take a second. And so that a computer where
    // this doesn't work says so before the first frame.
    MakeTransform();
    if (where == Where::kProcessor) return;
    device_ = FindCard();
    device_->GetImmediateContext(&context_);
    UINT reset_token = 0;
    Check(MFCreateDXGIDeviceManager(&reset_token, &manager_), "MFCreateDXGIDeviceManager");
    Check(manager_->ResetDevice(device_.Get(), reset_token), "ResetDevice");
  }

  void Decode(const SafeFrame& frame,
              const std::function<void(const Planes& planes)>& take) override {
    if (!transform_ || frame.shape != shape_) Begin(frame.shape);
    const LONGLONG time = ++frames_;
    Put(frame, time);
    for (;;) {
      MFT_OUTPUT_DATA_BUFFER output = {};
      ComPtr<IMFSample> sample;
      if (!device_) {
        sample = MakeSample();
        output.pSample = sample.Get();
      }
      DWORD status = 0;
      const HRESULT got = transform_->ProcessOutput(0, 1, &output, &status);
      if (output.pEvents) output.pEvents->Release();
      // A sample that the decoder made is ours to release.
      if (device_) sample.Attach(output.pSample);
      if (got == MF_E_TRANSFORM_STREAM_CHANGE) {
        ChooseOutput();
        continue;
      }
      Check(got, "decoding");
      LONGLONG its_time = 0;
      if (!sample || FAILED(sample->GetSampleTime(&its_time)) || its_time != time) {
        throw Failure{E_UNEXPECTED, "a picture of another frame"};
      }
      device_ ? TakeFromCard(sample.Get(), take) : TakeFromMemory(sample.Get(), take);
      return;
    }
  }

 private:
  void Begin(const Shape& shape) {
    if (device_ && !CanDecode(device_.Get(), shape.coded_width, shape.coded_height)) {
      throw Failure{E_NOTIMPL, "a picture of this size"};
    }
    shape_ = shape;
    readable_.Reset();
    transform_ = MakeTransform();
    if (device_) {
      Check(transform_->ProcessMessage(MFT_MESSAGE_SET_D3D_MANAGER,
                                       reinterpret_cast<ULONG_PTR>(manager_.Get())),
            "giving it the graphics card");
    }
    ComPtr<ICodecAPI> codec;
    Check(transform_.As(&codec), "ICodecAPI");
    // One picture for each frame, at once.
    VARIANT value = {};
    value.vt = VT_UI4;
    value.ulVal = 1;
    Check(codec->SetValue(&CODECAPI_AVLowLatencyMode, &value), "low latency");
    value.ulVal = device_ ? 1 : 0;
    Check(codec->SetValue(&CODECAPI_AVDecVideoAcceleration_H264, &value), "acceleration");

    ComPtr<IMFMediaType> type;
    Check(MFCreateMediaType(&type), "MFCreateMediaType");
    Check(type->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video), "major type");
    Check(type->SetGUID(MF_MT_SUBTYPE, MFVideoFormat_H264), "subtype");
    Check(type->SetUINT32(MF_MT_INTERLACE_MODE, MFVideoInterlace_Progressive), "interlacing");
    Check(MFSetAttributeSize(type.Get(), MF_MT_FRAME_SIZE,
                             static_cast<UINT32>(shape.coded_width),
                             static_cast<UINT32>(shape.coded_height)),
          "size");
    Check(transform_->SetInputType(0, type.Get(), 0), "SetInputType");
    ChooseOutput();
    Check(transform_->ProcessMessage(MFT_MESSAGE_NOTIFY_BEGIN_STREAMING, 0), "begin");
    Check(transform_->ProcessMessage(MFT_MESSAGE_NOTIFY_START_OF_STREAM, 0), "start");
  }

  void ChooseOutput() {
    for (DWORD i = 0;; ++i) {
      ComPtr<IMFMediaType> type;
      Check(transform_->GetOutputAvailableType(0, i, &type), "GetOutputAvailableType");
      GUID format = {};
      Check(type->GetGUID(MF_MT_SUBTYPE, &format), "format");
      if (format != MFVideoFormat_NV12) continue;
      Check(transform_->SetOutputType(0, type.Get(), 0), "SetOutputType");
      UINT32 width = 0;
      UINT32 height = 0;
      Check(MFGetAttributeSize(type.Get(), MF_MT_FRAME_SIZE, &width, &height), "output size");
      output_width_ = static_cast<int>(width);
      output_height_ = static_cast<int>(height);
      return;
    }
  }

  void Put(const SafeFrame& frame, LONGLONG time) {
    ComPtr<IMFSample> sample;
    ComPtr<IMFMediaBuffer> buffer;
    const DWORD length = static_cast<DWORD>(frame.data.size());
    Check(MFCreateSample(&sample), "MFCreateSample");
    Check(MFCreateMemoryBuffer(length, &buffer), "MFCreateMemoryBuffer");
    BYTE* bytes = nullptr;
    Check(buffer->Lock(&bytes, nullptr, nullptr), "Lock");
    std::memcpy(bytes, frame.data.data(), length);
    Check(buffer->Unlock(), "Unlock");
    Check(buffer->SetCurrentLength(length), "SetCurrentLength");
    Check(sample->AddBuffer(buffer.Get()), "AddBuffer");
    Check(sample->SetSampleTime(time), "SetSampleTime");
    Check(sample->SetSampleDuration(1), "SetSampleDuration");
    if (frame.is_key) Check(sample->SetUINT32(MFSampleExtension_CleanPoint, TRUE), "key frame");
    Check(transform_->ProcessInput(0, sample.Get(), 0), "ProcessInput");
  }

  ComPtr<IMFSample> MakeSample() {
    MFT_OUTPUT_STREAM_INFO info = {};
    Check(transform_->GetOutputStreamInfo(0, &info), "GetOutputStreamInfo");
    ComPtr<IMFSample> sample;
    ComPtr<IMFMediaBuffer> buffer;
    Check(MFCreateSample(&sample), "MFCreateSample");
    Check(MFCreateMemoryBuffer(info.cbSize, &buffer), "MFCreateMemoryBuffer");
    Check(sample->AddBuffer(buffer.Get()), "AddBuffer");
    return sample;
  }

  bool HoldsPicture(int width, int height) const {
    return width >= shape_.coded_width && height >= shape_.coded_height;
  }

  void TakeFromMemory(IMFSample* sample, const std::function<void(const Planes& planes)>& take) {
    ComPtr<IMFMediaBuffer> buffer;
    Check(sample->GetBufferByIndex(0, &buffer), "GetBufferByIndex");
    BYTE* bytes = nullptr;
    DWORD length = 0;
    Check(buffer->Lock(&bytes, nullptr, &length), "Lock");
    const size_t brightness = static_cast<size_t>(output_width_) * output_height_;
    if (!HoldsPicture(output_width_, output_height_) || length < brightness * 3 / 2) {
      buffer->Unlock();
      throw Failure{E_UNEXPECTED, "a picture of another size"};
    }
    take({bytes, bytes + brightness, output_width_});
    buffer->Unlock();
  }

  void TakeFromCard(IMFSample* sample, const std::function<void(const Planes& planes)>& take) {
    ComPtr<IMFMediaBuffer> buffer;
    ComPtr<IMFDXGIBuffer> on_card;
    ComPtr<ID3D11Texture2D> texture;
    UINT index = 0;
    Check(sample->GetBufferByIndex(0, &buffer), "GetBufferByIndex");
    // Otherwise the decoder uses the processor, and WebRTC's own is better at that.
    Check(buffer.As(&on_card), "a picture on the card");
    Check(on_card->GetResource(IID_PPV_ARGS(&texture)), "GetResource");
    Check(on_card->GetSubresourceIndex(&index), "GetSubresourceIndex");
    D3D11_TEXTURE2D_DESC about = {};
    texture->GetDesc(&about);
    const int width = static_cast<int>(about.Width);
    const int height = static_cast<int>(about.Height);
    if (about.Format != DXGI_FORMAT_NV12 || !HoldsPicture(width, height)) {
      throw Failure{E_UNEXPECTED, "a picture of another kind"};
    }
    if (!readable_ || readable_width_ != width || readable_height_ != height) {
      about.MipLevels = 1;
      about.ArraySize = 1;
      about.BindFlags = 0;
      about.MiscFlags = 0;
      about.Usage = D3D11_USAGE_STAGING;
      about.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
      Check(device_->CreateTexture2D(&about, nullptr, readable_.ReleaseAndGetAddressOf()),
            "a readable picture");
      readable_width_ = width;
      readable_height_ = height;
    }
    context_->CopySubresourceRegion(readable_.Get(), 0, 0, 0, 0, texture.Get(), index, nullptr);
    D3D11_MAPPED_SUBRESOURCE mapped = {};
    Check(context_->Map(readable_.Get(), 0, D3D11_MAP_READ, 0, &mapped), "reading the picture");
    const auto* const bytes = static_cast<const uint8_t*>(mapped.pData);
    const int stride = static_cast<int>(mapped.RowPitch);
    take({bytes, bytes + static_cast<size_t>(stride) * height, stride});
    context_->Unmap(readable_.Get(), 0);
  }

  ComPtr<ID3D11Device> device_;
  ComPtr<ID3D11DeviceContext> context_;
  ComPtr<IMFDXGIDeviceManager> manager_;
  ComPtr<IMFTransform> transform_;
  Shape shape_;
  int output_width_ = 0;
  int output_height_ = 0;
  ComPtr<ID3D11Texture2D> readable_;
  int readable_width_ = 0;
  int readable_height_ = 0;
  LONGLONG frames_ = 0;
};

}  // namespace

std::unique_ptr<Decoder> OpenDecoder(Where where) { return std::make_unique<DecoderImpl>(where); }

}  // namespace hw_watch
