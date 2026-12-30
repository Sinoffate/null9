// Checks the encoder on this computer's graphics cards, and measures what it saves.
//
// Without a graphics card, it checks everything around the encoder with Windows' own one.
#include <d3d11_4.h>
#include <d3dcompiler.h>
#include <dxgi1_6.h>
#include <mfapi.h>
#include <mferror.h>
#include <mftransform.h>
#include <wmcodecdsp.h>
#include <wrl/client.h>

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <functional>
#include <map>
#include <string>
#include <thread>
#include <vector>

#include "encoder.h"
#include "parts.h"
#include "small_picture.h"
#include "to_nv12.h"
#include "video_part.h"

namespace {

using hw_share::Check;
using hw_share::Encoder;
using hw_share::Failure;
using hw_share::Format;
using hw_share::Frame;
using hw_share::VideoPart;
using hw_share::Wanted;
using Microsoft::WRL::ComPtr;
using Clock = std::chrono::steady_clock;

int problems = 0;

void Expect(bool is_right, const char* what) {
  if (is_right) return;
  ++problems;
  std::printf("  WRONG: %s\n", what);
}

// Something like a desktop with a game on it: text that scrolls on the left, a detailed
// landscape that turns and comes closer at the top right, with leaves flying over it, and soft
// colors below.
constexpr char kScene[] = R"(
cbuffer Settings : register(b0) {
  float2 size;
  float frame;
  float unused;
};

float4 WholePicture(uint corner : SV_VertexID) : SV_Position {
  return float4(corner == 1 ? 3 : -1, corner == 2 ? -3 : 1, 0, 1);
}

float Random(float2 at) {
  return frac(sin(dot(at, float2(12.9898, 78.233))) * 43758.5453);
}

// Spots of all sizes, like leaves and rocks.
float Landscape(float2 at) {
  float result = 0;
  float part = 0.5;
  for (int i = 0; i < 7; ++i) {
    float2 cell = floor(at);
    float2 between = smoothstep(0, 1, at - cell);
    result += part * lerp(lerp(Random(cell), Random(cell + float2(1, 0)), between.x),
                          lerp(Random(cell + float2(0, 1)), Random(cell + 1), between.x),
                          between.y);
    part *= 0.7;
    at = at * 2.03 + 17;
  }
  return result;
}

float4 Scene(float4 place : SV_Position) : SV_Target {
  float2 at = place.xy / size;
  float3 color = 0.5 + 0.5 * sin(float3(at.x * 9, at.y * 7, (at.x + at.y) * 5)
                                 + frame * float3(0.05, 0.04, 0.03));
  if (at.x < 0.5) {
    float2 letter = floor((place.xy + float2(0, frame * 3)) / float2(2, 3));
    bool is_line = fmod(floor(letter.y / 7), 2) < 1;
    color = is_line && Random(letter) > 0.55 ? 0.1 : 0.95;
  } else if (at.y < 0.6) {
    float2 seen = (place.xy - size * float2(0.75, 0.3)) / size.y * (8 - 3 * sin(frame * 0.01));
    float turn = frame * 0.004;
    seen = float2(seen.x * cos(turn) - seen.y * sin(turn),
                  seen.x * sin(turn) + seen.y * cos(turn));
    float light = saturate(Landscape(seen + float2(frame * 0.15, 100)) * 0.7);
    float leaf = Landscape(seen * 1.5 + float2(50 - frame * 0.25, frame * 0.17));
    if (leaf > 1.05) light = saturate((leaf - 0.8) * 1.5);
    color = float3(light * 0.9, light, light * light);
  }
  return float4(color, 1);
}
)";

class Scene {
 public:
  Scene(ID3D11Device* device, int width, int height)
      : device_(device), width_(width), height_(height), to_nv12_(device) {
    device_->GetImmediateContext(&context_);
    const auto vertex = Compile("WholePicture", "vs_4_0");
    Check(device_->CreateVertexShader(vertex->GetBufferPointer(), vertex->GetBufferSize(),
                                      nullptr, &vertex_),
          "CreateVertexShader");
    const auto pixel = Compile("Scene", "ps_4_0");
    Check(device_->CreatePixelShader(pixel->GetBufferPointer(), pixel->GetBufferSize(), nullptr,
                                     &pixel_),
          "CreatePixelShader");
    const CD3D11_BUFFER_DESC settings(16, D3D11_BIND_CONSTANT_BUFFER);
    Check(device_->CreateBuffer(&settings, nullptr, &settings_), "CreateBuffer");
    const CD3D11_TEXTURE2D_DESC about(DXGI_FORMAT_B8G8R8A8_UNORM, width, height, 1, 1,
                                      D3D11_BIND_RENDER_TARGET | D3D11_BIND_SHADER_RESOURCE);
    Check(device_->CreateTexture2D(&about, nullptr, &texture_), "CreateTexture2D");
    Check(device_->CreateRenderTargetView(texture_.Get(), nullptr, &target_), "target");
    Check(device_->CreateShaderResourceView(texture_.Get(), nullptr, &view_), "view");
  }

  void Draw(int frame, ID3D11Texture2D* to) {
    const float settings[] = {static_cast<float>(width_), static_cast<float>(height_),
                              static_cast<float>(frame), 0};
    context_->UpdateSubresource(settings_.Get(), 0, nullptr, settings, 0, 0);
    context_->IASetPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
    context_->VSSetShader(vertex_.Get(), nullptr, 0);
    context_->PSSetShader(pixel_.Get(), nullptr, 0);
    context_->PSSetConstantBuffers(0, 1, settings_.GetAddressOf());
    const D3D11_VIEWPORT whole = {0, 0, settings[0], settings[1], 0, 1};
    context_->RSSetViewports(1, &whole);
    context_->OMSetRenderTargets(1, target_.GetAddressOf(), nullptr);
    context_->Draw(3, 0);
    context_->ClearState();
    to_nv12_.Convert(view_.Get(), to, width_, height_);
  }

  // The same picture as the last Draw(), in another size.
  void DrawAgain(ID3D11Texture2D* to, int width, int height) {
    to_nv12_.Convert(view_.Get(), to, width, height);
  }

  // The brightness of every pixel, as the encoder gets it.
  std::vector<uint8_t> Read(ID3D11Texture2D* nv12) {
    D3D11_TEXTURE2D_DESC about;
    nv12->GetDesc(&about);
    about.BindFlags = 0;
    about.MiscFlags = 0;
    about.Usage = D3D11_USAGE_STAGING;
    about.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
    ComPtr<ID3D11Texture2D> readable;
    Check(device_->CreateTexture2D(&about, nullptr, &readable), "readable texture");
    context_->CopyResource(readable.Get(), nv12);
    D3D11_MAPPED_SUBRESOURCE mapped;
    Check(context_->Map(readable.Get(), 0, D3D11_MAP_READ, 0, &mapped), "Map");
    std::vector<uint8_t> result(static_cast<size_t>(width_) * height_);
    for (int y = 0; y < height_; ++y) {
      const auto* const row =
          static_cast<const uint8_t*>(mapped.pData) + static_cast<size_t>(y) * mapped.RowPitch;
      std::memcpy(&result[static_cast<size_t>(y) * width_], row, width_);
    }
    context_->Unmap(readable.Get(), 0);
    return result;
  }

 private:
  static ComPtr<ID3DBlob> Compile(const char* function, const char* target) {
    ComPtr<ID3DBlob> code;
    ComPtr<ID3DBlob> errors;
    Check(D3DCompile(kScene, sizeof(kScene) - 1, nullptr, nullptr, nullptr, function, target, 0,
                     0, &code, &errors),
          function);
    return code;
  }

  ComPtr<ID3D11Device> device_;
  ComPtr<ID3D11DeviceContext> context_;
  const int width_;
  const int height_;
  hw_share::ToNv12 to_nv12_;
  ComPtr<ID3D11VertexShader> vertex_;
  ComPtr<ID3D11PixelShader> pixel_;
  ComPtr<ID3D11Buffer> settings_;
  ComPtr<ID3D11Texture2D> texture_;
  ComPtr<ID3D11RenderTargetView> target_;
  ComPtr<ID3D11ShaderResourceView> view_;
};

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

// Windows' own decoder, or nullptr if this computer has none. Those for H.265 and AV1 come from
// Microsoft's store.
ComPtr<IMFTransform> FindDecoder(Format format) {
  ComPtr<IMFTransform> transform;
  if (format == Format::kH264) {
    Check(CoCreateInstance(CLSID_CMSH264DecoderMFT, nullptr, CLSCTX_INPROC_SERVER,
                           IID_PPV_ARGS(&transform)),
          "decoder");
    return transform;
  }
  MFT_REGISTER_TYPE_INFO from = {MFMediaType_Video, TypeOf(format)};
  IMFActivate** found = nullptr;
  UINT32 count = 0;
  Check(MFTEnumEx(MFT_CATEGORY_VIDEO_DECODER,
                  MFT_ENUM_FLAG_SYNCMFT | MFT_ENUM_FLAG_SORTANDFILTER, &from, nullptr, &found,
                  &count),
        "MFTEnumEx");
  for (UINT32 i = 0; i < count; ++i) {
    if (!transform) found[i]->ActivateObject(IID_PPV_ARGS(&transform));
    found[i]->Release();
  }
  CoTaskMemFree(found);
  return transform;
}

// Opens frames again with Windows' own decoder, on the processor.
class Decoder {
 public:
  Decoder(ComPtr<IMFTransform> transform, const Wanted& wanted)
      : width_(wanted.width), height_(wanted.height), transform_(std::move(transform)) {
    ComPtr<IMFMediaType> type;
    Check(MFCreateMediaType(&type), "MFCreateMediaType");
    Check(type->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video), "major type");
    Check(type->SetGUID(MF_MT_SUBTYPE, TypeOf(wanted.format)), "subtype");
    Check(MFSetAttributeSize(type.Get(), MF_MT_FRAME_SIZE, width_, height_), "size");
    Check(transform_->SetInputType(0, type.Get(), 0), "decoder's input");
    ChooseOutput();
  }

  void Put(const Frame& frame) {
    ComPtr<IMFSample> sample;
    ComPtr<IMFMediaBuffer> buffer;
    const DWORD length = static_cast<DWORD>(frame.data.size());
    Check(MFCreateSample(&sample), "MFCreateSample");
    Check(MFCreateMemoryBuffer(length, &buffer), "MFCreateMemoryBuffer");
    BYTE* bytes = nullptr;
    Check(buffer->Lock(&bytes, nullptr, nullptr), "Lock");
    std::memcpy(bytes, frame.data.data(), length);
    buffer->Unlock();
    buffer->SetCurrentLength(length);
    Check(sample->AddBuffer(buffer.Get()), "AddBuffer");
    Check(sample->SetSampleTime(frame.time_us * 10), "SetSampleTime");
    Check(transform_->ProcessInput(0, sample.Get(), 0), "decoder's ProcessInput");
    Receive();
  }

  void Finish() {
    Check(transform_->ProcessMessage(MFT_MESSAGE_COMMAND_DRAIN, 0), "drain");
    Receive();
  }

  // The brightness of every pixel, by time.
  std::map<int64_t, std::vector<uint8_t>> pictures;

 private:
  void ChooseOutput() {
    for (DWORD i = 0;; ++i) {
      ComPtr<IMFMediaType> type;
      Check(transform_->GetOutputAvailableType(0, i, &type), "decoder's output");
      GUID format = {};
      type->GetGUID(MF_MT_SUBTYPE, &format);
      if (format != MFVideoFormat_NV12) continue;
      Check(transform_->SetOutputType(0, type.Get(), 0), "decoder's output");
      stride_ = static_cast<int>(MFGetAttributeUINT32(type.Get(), MF_MT_DEFAULT_STRIDE, 0));
      if (stride_ == 0) {
        UINT32 coded_width = 0;
        UINT32 coded_height = 0;
        MFGetAttributeSize(type.Get(), MF_MT_FRAME_SIZE, &coded_width, &coded_height);
        stride_ = static_cast<int>(coded_width);
      }
      return;
    }
  }

  void Receive() {
    for (;;) {
      MFT_OUTPUT_STREAM_INFO info = {};
      Check(transform_->GetOutputStreamInfo(0, &info), "decoder's GetOutputStreamInfo");
      ComPtr<IMFSample> sample;
      ComPtr<IMFMediaBuffer> buffer;
      Check(MFCreateSample(&sample), "MFCreateSample");
      Check(MFCreateMemoryBuffer(info.cbSize, &buffer), "MFCreateMemoryBuffer");
      Check(sample->AddBuffer(buffer.Get()), "AddBuffer");
      MFT_OUTPUT_DATA_BUFFER output = {};
      output.pSample = sample.Get();
      DWORD status = 0;
      const HRESULT got = transform_->ProcessOutput(0, 1, &output, &status);
      if (output.pEvents) output.pEvents->Release();
      if (got == MF_E_TRANSFORM_NEED_MORE_INPUT) return;
      if (got == MF_E_TRANSFORM_STREAM_CHANGE) {
        ChooseOutput();
        continue;
      }
      Check(got, "decoder's ProcessOutput");
      LONGLONG time = 0;
      sample->GetSampleTime(&time);
      BYTE* bytes = nullptr;
      DWORD length = 0;
      Check(buffer->Lock(&bytes, nullptr, &length), "Lock");
      std::vector<uint8_t> picture;
      if (length >= static_cast<DWORD>(stride_) * height_) {
        picture.resize(static_cast<size_t>(width_) * height_);
        for (int y = 0; y < height_; ++y) {
          std::memcpy(&picture[static_cast<size_t>(y) * width_],
                      bytes + static_cast<size_t>(y) * stride_, width_);
        }
      }
      buffer->Unlock();
      pictures[time / 10] = std::move(picture);
    }
  }

  const int width_;
  const int height_;
  int stride_ = 0;
  const ComPtr<IMFTransform> transform_;
};

// A part of the picture, from 0 to 1.
struct Area {
  double left;
  double top;
  double right;
  double bottom;
};
constexpr Area kText = {0, 0, 0.5, 1};
constexpr Area kLandscape = {0.5, 0, 1, 0.6};

// How alike two pictures are there, in decibels. Above 30 looks right, and 1 more is a
// difference that can just be seen.
double Likeness(const std::vector<uint8_t>& a, const std::vector<uint8_t>& b, int width,
                int height, const Area& area) {
  if (a.empty() || a.size() != b.size()) return 0;
  int64_t sum = 0;
  int64_t count = 0;
  for (int y = static_cast<int>(area.top * height); y < area.bottom * height; ++y) {
    for (int x = static_cast<int>(area.left * width); x < area.right * width; ++x) {
      const size_t at = static_cast<size_t>(y) * width + x;
      const int difference = a[at] - b[at];
      sum += difference * difference;
      ++count;
    }
  }
  if (sum == 0) return 99;
  return 10 * std::log10(255.0 * 255.0 * static_cast<double>(count) / static_cast<double>(sum));
}

int64_t ProcessorMicroseconds() {
  FILETIME created, ended, kernel, user;
  GetProcessTimes(GetCurrentProcess(), &created, &ended, &kernel, &user);
  const auto ticks = [](FILETIME time) {
    return static_cast<int64_t>(time.dwHighDateTime) << 32 | time.dwLowDateTime;
  };
  return (ticks(kernel) + ticks(user)) / 10;
}

using Open = std::function<std::unique_ptr<Encoder>(ID3D11Device*, const Wanted&, Failure*)>;

std::unique_ptr<Encoder> MustOpen(const Open& open, ID3D11Device* device, const Wanted& wanted) {
  Failure failure = {};
  auto encoder = open(device, wanted, &failure);
  if (!encoder) throw failure.code ? failure : Failure{E_FAIL, "no encoder"};
  return encoder;
}

Open Nvenc(int preset) {
  return [preset](ID3D11Device* device, const Wanted& wanted, Failure* failure) {
    return hw_share::OpenNvenc(device, wanted, preset, failure);
  };
}

std::unique_ptr<Encoder> OpenProcessor(ID3D11Device* device, const Wanted& wanted, Failure*) {
  return hw_share::OpenOnProcessor(device, wanted);
}

// Waits for the frames that are still being encoded.
void TakeRest(Encoder* encoder, size_t sent, std::vector<Frame>* frames) {
  const auto until = Clock::now() + std::chrono::seconds(1);
  while (frames->size() < sent && Clock::now() < until) {
    Frame frame;
    if (encoder->Take(&frame, std::chrono::milliseconds(1))) frames->push_back(std::move(frame));
  }
}

// Whether the pictures arrive, whole and in order, with key frames only when asked for.
void CheckPictures(ID3D11Device* device, const Open& open, Format format = Format::kH264) {
  // Few bits for this picture, so that a better preset shows.
  const Wanted wanted = {1920, 1080, 60, 8000, format};
  constexpr int kCount = 90;
  constexpr int kAskAt = 45;
  Scene scene(device, wanted.width, wanted.height);
  const auto encoder = MustOpen(open, device, wanted);
  std::printf("  %ls\n", encoder->name().c_str());

  std::map<int64_t, std::vector<uint8_t>> drawn;
  std::vector<Frame> frames;
  for (int i = 0; i < kCount; ++i) {
    ID3D11Texture2D* target = nullptr;
    for (int attempt = 0; attempt < 100 && !target; ++attempt) {
      Frame frame;
      while (encoder->Take(&frame, {})) frames.push_back(std::move(frame));
      target = encoder->Target();
      if (!target) std::this_thread::sleep_for(std::chrono::milliseconds(2));
    }
    if (!target) throw Failure{E_FAIL, "the encoder stopped taking pictures"};
    scene.Draw(i, target);
    const int64_t time = 1'000'000LL * i / wanted.frame_rate;
    if (i % 15 == 14) drawn[time] = scene.Read(target);
    encoder->Send(time, i == kAskAt);
  }
  TakeRest(encoder.get(), kCount, &frames);

  Expect(frames.size() == kCount, "one frame has to come out for each picture");
  std::string keys;
  int64_t last = -1;
  bool is_in_order = true;
  for (const Frame& frame : frames) {
    is_in_order &= frame.time_us > last;
    last = frame.time_us;
    if (frame.is_key) {
      keys += " " + std::to_string((frame.time_us * wanted.frame_rate + 500'000) / 1'000'000);
    }
  }
  Expect(is_in_order, "frames have to come out in order");
  Expect(keys == " 0 " + std::to_string(kAskAt), "key frames have to come when asked for only");
  if (format != Format::kH264) hw_share::PrintParts(frames, format);
  if (format == Format::kAv1) {
    Expect(hw_share::HaveAv1Headers(frames), "each key frame has to have the sequence header");
  }
  auto transform = FindDecoder(format);
  if (!transform) {
    std::printf("  Windows has no decoder for this here, so nobody looked at the pictures.\n");
    return;
  }
  Decoder decoder(std::move(transform), wanted);
  for (const Frame& frame : frames) decoder.Put(frame);
  decoder.Finish();
  double text = 0;
  double landscape = 0;
  // Just after the start, when everything is new.
  double first_text = -1;
  for (const auto& [time, original] : drawn) {
    const auto& picture = original;
    const auto& decoded = decoder.pictures[time];
    Expect(decoded.size() == picture.size(), "every frame has to give a picture");
    const auto likeness = [&](const Area& area) {
      return Likeness(picture, decoded, wanted.width, wanted.height, area) /
             static_cast<double>(drawn.size());
    };
    const double part = likeness(kText);
    if (first_text < 0) first_text = part * static_cast<double>(drawn.size());
    text += part;
    landscape += likeness(kLandscape);
  }
  size_t bytes = 0;
  size_t largest = 0;
  // Two encoders with the same mark gave exactly the same frames.
  uint32_t mark = 2166136261;
  for (const Frame& frame : frames) {
    bytes += frame.data.size();
    largest = std::max(largest, frame.data.size());
    for (const uint8_t byte : frame.data) mark = (mark ^ byte) * 16777619;
  }
  std::printf("  text %.2f dB (at first %.2f), landscape %.2f, %.0f kbps, largest frame %zu KB, "
              "mark %08x\n",
              text, first_text, landscape,
              static_cast<double>(bytes) * 8 * wanted.frame_rate / kCount / 1000,
              largest / 1000, mark);
  Expect(text > 22 && landscape > 22, "the decoded picture has to look like the drawn one");
}

// Encodes at full speed for a while, as a share would.
void Measure(ID3D11Device* device, const Open& open, const Wanted& wanted, bool is_on_card) {
  constexpr int kSeconds = 4;
  Scene scene(device, wanted.width, wanted.height);
  const auto encoder = MustOpen(open, device, wanted);
  VideoPart video;

  const int count = wanted.frame_rate * kSeconds;
  std::vector<Frame> frames;
  size_t sent = 0;
  const auto start = Clock::now();
  const int64_t processor = ProcessorMicroseconds();
  for (int i = 0; i < count; ++i) {
    std::this_thread::sleep_until(start + std::chrono::microseconds(1'000'000LL * i /
                                                                   wanted.frame_rate));
    Frame frame;
    while (encoder->Take(&frame, {})) frames.push_back(std::move(frame));
    // Halfway, as when the connection gets worse.
    if (i == count / 2) encoder->SetBitrate(wanted.kbps / 2);
    ID3D11Texture2D* const target = encoder->Target();
    if (!target) continue;
    scene.Draw(i, target);
    encoder->Send(1'000'000LL * i / wanted.frame_rate, i == 0);
    ++sent;
  }
  const double busy = video.Busy();
  TakeRest(encoder.get(), sent, &frames);
  const double seconds = std::chrono::duration<double>(Clock::now() - start).count();
  const double used = static_cast<double>(ProcessorMicroseconds() - processor) / 1e6;

  std::vector<int64_t> took;
  // The first second of each half is left out, while the encoder settles.
  double bits[2] = {};
  for (const Frame& frame : frames) {
    took.push_back(frame.took_us);
    const double at = static_cast<double>(frame.time_us) / 1e6;
    const int half = at < kSeconds / 2.0 ? 0 : 1;
    if (at - half * kSeconds / 2.0 >= 1) bits[half] += static_cast<double>(frame.data.size()) * 8;
  }
  std::sort(took.begin(), took.end());
  const auto at = [&](double part) {
    return took.empty() ? 0
                        : static_cast<double>(took[static_cast<size_t>(
                              part * static_cast<double>(took.size() - 1))]) / 1000;
  };
  const double full = bits[0] / (kSeconds / 2.0 - 1) / 1000;
  const double half = bits[1] / (kSeconds / 2.0 - 1) / 1000;
  std::printf("  %dx%d at %d: %.1f frames a second, processor %.0f%% of one core, "
              "%.1f ms a frame (slowest 1%%: %.1f), %.0f then %.0f kbps of %d then %d",
              wanted.width, wanted.height, wanted.frame_rate,
              static_cast<double>(frames.size()) / seconds, used / seconds * 100, at(0.5),
              at(0.99), full, half, wanted.kbps, wanted.kbps / 2);
  if (busy >= 0) {
    std::printf(", video part of the card %.0f%% busy\n", busy);
  } else {
    std::printf(", video part of the card not used\n");
  }
  std::fflush(stdout);
  if (!is_on_card) return;
  if (frames.size() < static_cast<size_t>(count) * 95 / 100) {
    // Small cards are not fast enough for 4K. A share then has to use fewer frames.
    std::printf("  This card can't keep up with that.\n");
    Expect(wanted.height > 1080, "too many frames were left out");
  }
  Expect(half < full * 0.75, "the bitrate has to follow a change");
  Expect(busy > 0, "Windows has to see the card's video part at work");
}

#ifdef TWO_SIZES
// TRIAL ONLY, for issue 627: what a second, smaller size of the same share costs the card.
// Both get a key frame every two seconds, as after a change of size.
void MeasureSizes(ID3D11Device* device, const Open& open, const Wanted& sharp, int light_height,
                  int light_kbps, bool is_on_card) {
  constexpr int kSeconds = 5;
  Scene scene(device, sharp.width, sharp.height);
  struct Size {
    Wanted wanted;
    std::unique_ptr<Encoder> encoder;
    std::vector<Frame> frames;
    size_t sent = 0;
  };
  std::vector<Size> sizes;
  sizes.push_back({sharp, MustOpen(open, device, sharp), {}, 0});
  if (light_height) {
    Wanted light = sharp;
    light.width = sharp.width * light_height / sharp.height / 2 * 2;
    light.height = light_height;
    light.kbps = light_kbps;
    sizes.push_back({light, MustOpen(open, device, light), {}, 0});
  }
  VideoPart video;
  const int count = sharp.frame_rate * kSeconds;
  const auto start = Clock::now();
  const int64_t processor = ProcessorMicroseconds();
  for (int i = 0; i < count; ++i) {
    std::this_thread::sleep_until(start + std::chrono::microseconds(1'000'000LL * i /
                                                                   sharp.frame_rate));
    std::vector<ID3D11Texture2D*> targets;
    bool is_ready = true;
    for (Size& size : sizes) {
      Frame frame;
      while (size.encoder->Take(&frame, {})) size.frames.push_back(std::move(frame));
      targets.push_back(size.encoder->Target());
      is_ready &= targets.back() != nullptr;
    }
    // Both or none, as the share part does it.
    if (!is_ready) continue;
    scene.Draw(i, targets[0]);
    if (sizes.size() > 1) {
      scene.DrawAgain(targets[1], sizes[1].wanted.width, sizes[1].wanted.height);
    }
    for (Size& size : sizes) {
      size.encoder->Send(1'000'000LL * i / sharp.frame_rate, i % (sharp.frame_rate * 2) == 0);
      ++size.sent;
    }
  }
  const double busy = video.Busy();
  const double seconds = std::chrono::duration<double>(Clock::now() - start).count();
  const double used = static_cast<double>(ProcessorMicroseconds() - processor) / 1e6;
  for (Size& size : sizes) TakeRest(size.encoder.get(), size.sent, &size.frames);
  std::printf("  %dx%d at %d", sharp.width, sharp.height, sharp.frame_rate);
  if (light_height) {
    std::printf(" and %d lines", light_height);
  } else {
    std::printf(" alone");
  }
  std::printf(": video part %.0f%% busy, processor %.0f%% of one core\n", busy,
              used / seconds * 100);
  for (const Size& size : sizes) {
    std::vector<int64_t> took;
    double bits = 0;
    for (const Frame& frame : size.frames) {
      took.push_back(frame.took_us);
      bits += static_cast<double>(frame.data.size()) * 8;
    }
    std::sort(took.begin(), took.end());
    const auto at = [&](double part) {
      return took.empty() ? 0
                          : static_cast<double>(took[static_cast<size_t>(
                                part * static_cast<double>(took.size() - 1))]) / 1000;
    };
    std::printf("    %4d lines: %zu of %d pictures, %.1f ms each (slowest 1%%: %.1f), %.0f kbps\n",
                size.wanted.height, size.frames.size(), count, at(0.5), at(0.99),
                bits / kSeconds / 1000);
    if (is_on_card && size.wanted.height <= 1080 && sharp.height <= 1080) {
      Expect(size.frames.size() >= static_cast<size_t>(count) * 95 / 100,
             "too many frames were left out");
    }
  }
  std::fflush(stdout);
}
#endif

ComPtr<ID3D11Device> MakeDevice(IDXGIAdapter1* adapter) {
  ComPtr<ID3D11Device> device;
  Check(D3D11CreateDevice(adapter, adapter ? D3D_DRIVER_TYPE_UNKNOWN : D3D_DRIVER_TYPE_WARP,
                          nullptr, D3D11_CREATE_DEVICE_BGRA_SUPPORT, nullptr, 0,
                          D3D11_SDK_VERSION, &device, nullptr, nullptr),
        "D3D11CreateDevice");
  ComPtr<ID3D11Multithread> threads;
  Check(device.As(&threads), "ID3D11Multithread");
  threads->SetMultithreadProtected(TRUE);
  return device;
}

// A picture whose left half is orange and whose right half is green must stay that when it is
// made small.
void CheckSmall(ID3D11Device* device) {
  constexpr UINT kWidth = 3840;
  constexpr UINT kHeight = 1080;
  std::vector<uint32_t> pixels(kWidth * kHeight);
  for (UINT i = 0; i < pixels.size(); ++i) {
    pixels[i] = i % kWidth < kWidth / 2 ? 0xffff8000 : 0xff00ff00;  // Blue comes first.
  }
  const CD3D11_TEXTURE2D_DESC about(DXGI_FORMAT_B8G8R8A8_UNORM, kWidth, kHeight, 1, 1,
                                    D3D11_BIND_SHADER_RESOURCE);
  const D3D11_SUBRESOURCE_DATA data = {pixels.data(), kWidth * 4, 0};
  ComPtr<ID3D11Texture2D> texture;
  Check(device->CreateTexture2D(&about, &data, &texture), "CreateTexture2D");
  ComPtr<ID3D11ShaderResourceView> view;
  Check(device->CreateShaderResourceView(texture.Get(), nullptr, &view), "view");
  hw_share::SmallPicture shrinker(device);
  // One is shrunk. The other has the size of the original, and its colors have to change from one
  // pixel to the next.
  constexpr struct {
    int most_width, most_height, width, height, beside;
  } kLooks[] = {{960, 540, 960, 270, 2}, {1920, 1080, 1920, 1080, 1}};
  for (const auto& wanted : kLooks) {
    const bool is_whole = wanted.height == 1080;
    ComPtr<ID3D11ShaderResourceView> shown = view;
    if (is_whole) {
      const CD3D11_TEXTURE2D_DESC half(DXGI_FORMAT_B8G8R8A8_UNORM, 1920, 1080, 1, 1,
                                       D3D11_BIND_SHADER_RESOURCE);
      // The middle of the picture above.
      const D3D11_SUBRESOURCE_DATA middle = {pixels.data() + 960, kWidth * 4, 0};
      Check(device->CreateTexture2D(&half, &middle, texture.ReleaseAndGetAddressOf()),
            "CreateTexture2D");
      Check(device->CreateShaderResourceView(texture.Get(), nullptr,
                                             shown.ReleaseAndGetAddressOf()),
            "view");
    }
    bool is_right = false;
    const auto look = [&](const uint8_t* rows, int stride, int width, int height) {
      is_right = width == wanted.width && height == wanted.height;
      for (int y = 0; is_right && y < height; ++y) {
        const uint8_t* const row = rows + static_cast<size_t>(y) * stride;
        const uint8_t* const left = row + (width / 2 - wanted.beside) * 4;
        const uint8_t* const right = row + (width / 2 + wanted.beside - 1) * 4;
        is_right = left[0] == 255 && left[1] == 128 && left[2] == 0 && left[3] == 255 &&
                   right[0] == 0 && right[1] == 255 && right[2] == 0 && right[3] == 255;
      }
    };
    Expect(!shrinker.Take(look), "there is no small picture before the first");
    shrinker.Begin(shown.Get(), is_whole ? 1920 : kWidth, kHeight, wanted.most_width,
                   wanted.most_height);
    bool is_there = false;
    for (int i = 0; i < 200 && !is_there; ++i) {
      is_there = shrinker.Take(look);
      if (!is_there) Sleep(10);
    }
    Expect(is_there, "the small picture arrives");
    Expect(is_right, "the small picture has the right size and colors");
    Expect(!shrinker.Take(look), "each small picture comes once");
  }
}

// Runs one part of the test, and goes on with the next if it fails.
template <typename Part>
void Try(const char* what, Part part) {
  try {
    part();
  } catch (const Failure& failure) {
    ++problems;
    std::printf("  WRONG: %s failed at \"%s\" with 0x%08lX\n", what, failure.where,
                static_cast<unsigned long>(failure.code));
  }
  std::fflush(stdout);
}

constexpr Wanted kSizes[] = {
    {1920, 1080, 60, 12000}, {3840, 2160, 60, 40000}};

// Whether this encoder works at all on this card.
bool IsThere(IDXGIAdapter1* adapter, const char* what, const Open& open,
             Format format = Format::kH264) {
  Failure failure = {};
  Wanted wanted = kSizes[0];
  wanted.format = format;
  const auto encoder = open(MakeDevice(adapter).Get(), wanted, &failure);
  if (encoder) return true;
  std::printf("  %s: not here (\"%s\", 0x%08lX)\n", what,
              failure.where ? failure.where : "none found",
              static_cast<unsigned long>(failure.code));
  return false;
}

void TestCard(IDXGIAdapter1* adapter, const char* what, const Open& open, bool is_measured,
              Format format = Format::kH264) {
  std::printf(" %s\n", what);
  Try("the check of the pictures",
      [&] { CheckPictures(MakeDevice(adapter).Get(), open, format); });
  if (!is_measured) return;
  for (Wanted wanted : kSizes) {
    wanted.format = format;
    Try("the measurement", [&] { Measure(MakeDevice(adapter).Get(), open, wanted, true); });
  }
}

#ifdef TWO_SIZES
void TestSizes(IDXGIAdapter1* adapter, const char* what, const Open& open, bool is_on_card) {
  std::printf(" %s\n", what);
  constexpr struct {
    int height, kbps;
  } kLights[] = {{0, 0}, {540, 1200}, {720, 2000}};
  constexpr Wanted kSharp[] = {
      {1920, 1080, 60, 12000}, {2560, 1440, 60, 20000}, {3840, 2160, 60, 40000}};
  for (const Wanted& sharp : kSharp) {
    if (!is_on_card && sharp.height > 1080) break;
    for (const auto& light : kLights) {
      Try("the measurement", [&] {
        MeasureSizes(MakeDevice(adapter).Get(), open, sharp, light.height, light.kbps,
                     is_on_card);
      });
    }
  }
}

int Run() {
  Check(CoInitializeEx(nullptr, COINIT_MULTITHREADED), "CoInitializeEx");
  timeBeginPeriod(1);
  std::printf("What a second, smaller size of a stream costs. This takes about 2 minutes.\n");
  ComPtr<IDXGIFactory1> factory;
  Check(CreateDXGIFactory1(IID_PPV_ARGS(&factory)), "CreateDXGIFactory1");
  int working = 0;
  ComPtr<IDXGIAdapter1> adapter;
  for (UINT i = 0; factory->EnumAdapters1(i, adapter.ReleaseAndGetAddressOf()) == S_OK; ++i) {
    DXGI_ADAPTER_DESC1 about;
    Check(adapter->GetDesc1(&about), "GetDesc1");
    constexpr UINT kMicrosoft = 0x1414;
    if (about.Flags & DXGI_ADAPTER_FLAG_SOFTWARE || about.VendorId == kMicrosoft) continue;
    std::printf("Graphics card: %ls\n", about.Description);
    Try("this card", [&] {
      if (IsThere(adapter.Get(), "NVENC", Nvenc(hw_share::kBestPreset))) {
        ++working;
        TestSizes(adapter.Get(), "NVIDIA's own way", Nvenc(hw_share::kBestPreset), true);
      }
      if (IsThere(adapter.Get(), "Windows' way to the card", hw_share::OpenMediaFoundation)) {
        ++working;
        TestSizes(adapter.Get(), "Windows' way to the card", hw_share::OpenMediaFoundation, true);
      }
    });
  }
  if (!working) TestSizes(nullptr, "No card here, so on the processor", OpenProcessor, false);
  if (problems) {
    std::printf("%d things are wrong.\n", problems);
  } else {
    std::printf("Done.\n");
  }
  return problems ? 1 : 0;
}
#else
int Run() {
  Check(CoInitializeEx(nullptr, COINIT_MULTITHREADED), "CoInitializeEx");
  timeBeginPeriod(1);

  ComPtr<IDXGIFactory1> factory;
  Check(CreateDXGIFactory1(IID_PPV_ARGS(&factory)), "CreateDXGIFactory1");
  int working = 0;
  ComPtr<IDXGIAdapter1> first;
  ComPtr<IDXGIAdapter1> adapter;
  for (UINT i = 0; factory->EnumAdapters1(i, adapter.ReleaseAndGetAddressOf()) == S_OK; ++i) {
    DXGI_ADAPTER_DESC1 about;
    Check(adapter->GetDesc1(&about), "GetDesc1");
    constexpr UINT kMicrosoft = 0x1414;
    if (about.Flags & DXGI_ADAPTER_FLAG_SOFTWARE || about.VendorId == kMicrosoft) continue;
    std::printf("Graphics card: %ls\n", about.Description);
    if (!first) first = adapter;
    Try("the small picture", [&] { CheckSmall(MakeDevice(adapter.Get()).Get()); });
    Try("this card", [&] {
      if (IsThere(adapter.Get(), "NVENC", Nvenc(hw_share::kBestPreset))) {
        ++working;
        for (int preset = hw_share::kFastestPreset; preset <= hw_share::kBestPreset; ++preset) {
          TestCard(adapter.Get(), "NVIDIA's own way", Nvenc(preset),
                   preset == hw_share::kBestPreset);
        }
      }
      for (const Format format : {Format::kH265, Format::kAv1}) {
        const std::string name = hw_share::NameOf(format);
        if (!IsThere(adapter.Get(), ("NVENC with " + name).c_str(),
                     Nvenc(hw_share::kBestPreset), format)) {
          continue;
        }
        for (const int preset : {hw_share::kFastestPreset, hw_share::kBestPreset}) {
          TestCard(adapter.Get(), ("NVIDIA's own way, " + name).c_str(), Nvenc(preset),
                   preset == hw_share::kBestPreset, format);
        }
      }
      if (IsThere(adapter.Get(), "Windows' way to the card", hw_share::OpenMediaFoundation)) {
        ++working;
        TestCard(adapter.Get(), "Windows' way to the card", hw_share::OpenMediaFoundation, true);
      }
      for (const Format format : {Format::kH265, Format::kAv1}) {
        const std::string name = hw_share::NameOf(format);
        if (IsThere(adapter.Get(), ("Windows' way to the card with " + name).c_str(),
                    hw_share::OpenMediaFoundation, format)) {
          TestCard(adapter.Get(), ("Windows' way to the card, " + name).c_str(),
                   hw_share::OpenMediaFoundation, true, format);
        }
      }
    });
  }

  std::printf("For comparison, Windows' own encoder on the processor\n");
  Try("the processor", [&] {
    const auto device = MakeDevice(first.Get());
    CheckSmall(device.Get());
    CheckPictures(device.Get(), OpenProcessor);
    Measure(device.Get(), OpenProcessor, kSizes[0], false);
  });

  if (problems) {
    std::printf("%d things are wrong.\n", problems);
  } else if (working == 0) {
    std::printf("No graphics card here can encode, so shares would use the processor.\n");
  } else {
    std::printf("Everything is right. The graphics card encodes.\n");
  }
  return problems ? 1 : 0;
}
#endif

}  // namespace

int main() {
  try {
    return Run();
  } catch (const Failure& failure) {
    std::printf("Failed at \"%s\" with 0x%08lX\n", failure.where,
                static_cast<unsigned long>(failure.code));
    return 1;
  }
}
