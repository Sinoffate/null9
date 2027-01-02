#include "driver.h"

#include <algorithm>
#include <cstring>
#include <optional>

#include "failure.h"

namespace hw_watch {

using Microsoft::WRL::ComPtr;

namespace {

// Drivers want the size of the pictures' memory, and of what they read, in steps of this.
constexpr UINT kStep = 128;

constexpr UINT RoundUp(UINT value) { return (value + kStep - 1) / kStep * kStep; }

}  // namespace

Driver::Driver(const GUID& profile) : profile_(profile), device_(FindCard(profile)) {
  ComPtr<ID3D11DeviceContext> context;
  device_->GetImmediateContext(&context);
  Check(device_.As(&video_), "ID3D11VideoDevice");
  Check(context.As(&context_), "ID3D11VideoContext");
}

void Driver::Prepare(const Shape& shape, uint32_t pictures) {
  if (!CanDecode(device_.Get(), profile_, shape.coded_width, shape.coded_height)) {
    throw Failure{E_NOTIMPL, "a picture of this size"};
  }
  views_.clear();
  decoder_.Reset();
  shape_ = shape;

  D3D11_VIDEO_DECODER_DESC about = {};
  about.Guid = profile_;
  about.SampleWidth = static_cast<UINT>(shape_.coded_width);
  about.SampleHeight = static_cast<UINT>(shape_.coded_height);
  about.OutputFormat = DXGI_FORMAT_NV12;
  UINT ways = 0;
  Check(video_->GetVideoDecoderConfigCount(&about, &ways), "GetVideoDecoderConfigCount");
  std::optional<D3D11_VIDEO_DECODER_CONFIG> chosen;
  for (UINT i = 0; i < ways && !chosen; ++i) {
    D3D11_VIDEO_DECODER_CONFIG way = {};
    Check(video_->GetVideoDecoderConfig(&about, i, &way), "GetVideoDecoderConfig");
    // The card reads the compressed parts itself. There is no other way for these formats.
    if (way.ConfigBitstreamRaw == 1) chosen = way;
  }
  if (!chosen) throw Failure{E_NOTIMPL, "a way to decode"};
  Check(video_->CreateVideoDecoder(&about, &*chosen, &decoder_), "CreateVideoDecoder");

  D3D11_TEXTURE2D_DESC picture = {};
  picture.Width = RoundUp(about.SampleWidth);
  picture.Height = RoundUp(about.SampleHeight);
  picture.MipLevels = 1;
  picture.ArraySize = pictures;
  picture.Format = DXGI_FORMAT_NV12;
  picture.SampleDesc.Count = 1;
  picture.Usage = D3D11_USAGE_DEFAULT;
  picture.BindFlags = D3D11_BIND_DECODER;
  Check(device_->CreateTexture2D(&picture, nullptr, texture_.ReleaseAndGetAddressOf()),
        "memory for the pictures");
  for (UINT i = 0; i < pictures; ++i) {
    D3D11_VIDEO_DECODER_OUTPUT_VIEW_DESC where = {};
    where.DecodeProfile = profile_;
    where.ViewDimension = D3D11_VDOV_DIMENSION_TEXTURE2D;
    where.Texture2D.ArraySlice = i;
    ComPtr<ID3D11VideoDecoderOutputView> view;
    Check(video_->CreateVideoDecoderOutputView(texture_.Get(), &where, &view),
          "CreateVideoDecoderOutputView");
    views_.push_back(std::move(view));
  }
}

void Driver::Begin(size_t place) {
  if (place >= views_.size()) throw Failure{E_UNEXPECTED, "no place for the picture"};
  place_ = place;
  buffers_.clear();
  // The card may still be busy with the picture before this one.
  HRESULT begun = E_PENDING;
  for (int attempt = 0; attempt < 200 && begun == E_PENDING; ++attempt) {
    if (attempt > 0) Sleep(1);
    begun = context_->DecoderBeginFrame(decoder_.Get(), views_[place].Get(), 0, nullptr);
  }
  Check(begun, "DecoderBeginFrame");
}

// A buffer of the driver with room for this many bytes, and how many it has room for.
std::pair<uint8_t*, size_t> Driver::Open(D3D11_VIDEO_DECODER_BUFFER_TYPE type, size_t size) {
  void* data = nullptr;
  UINT room = 0;
  Check(context_->GetDecoderBuffer(decoder_.Get(), type, &room, &data), "GetDecoderBuffer");
  if (!data || room < size) throw Failure{E_OUTOFMEMORY, "room in the driver's buffer"};
  return {static_cast<uint8_t*>(data), room};
}

void Driver::Close(D3D11_VIDEO_DECODER_BUFFER_TYPE type, size_t size) {
  Check(context_->ReleaseDecoderBuffer(decoder_.Get(), type), "ReleaseDecoderBuffer");
  D3D11_VIDEO_DECODER_BUFFER_DESC buffer = {};
  buffer.BufferType = type;
  buffer.DataSize = static_cast<UINT>(size);
  buffers_.push_back(buffer);
}

void Driver::Put(D3D11_VIDEO_DECODER_BUFFER_TYPE type, const void* data, size_t size) {
  std::memcpy(Open(type, size).first, data, size);
  Close(type, size);
}

size_t Driver::PutCompressed(const std::vector<Part>& parts) {
  size_t size = 0;
  for (const Part& part : parts) size += part.size;
  const auto [data, room] = Open(D3D11_VIDEO_DECODER_BUFFER_BITSTREAM, size);
  const size_t whole = std::min<size_t>(RoundUp(static_cast<UINT>(size)), room);
  size_t at = 0;
  for (const Part& part : parts) {
    std::memcpy(data + at, part.data, part.size);
    at += part.size;
  }
  std::memset(data + at, 0, whole - at);
  Close(D3D11_VIDEO_DECODER_BUFFER_BITSTREAM, whole);
  return whole;
}

void Driver::Finish(const TakePlanes& take) {
  Check(context_->SubmitDecoderBuffers(decoder_.Get(), static_cast<UINT>(buffers_.size()),
                                       buffers_.data()),
        "SubmitDecoderBuffers");
  Check(context_->DecoderEndFrame(decoder_.Get()), "DecoderEndFrame");
  read_back_.Read(device_.Get(), texture_.Get(), static_cast<UINT>(place_), shape_, take);
}

}  // namespace hw_watch
