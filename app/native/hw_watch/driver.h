// Has the driver of the card decode pictures, without Windows' decoder in between. H.265 and AV1
// have this in common: what the values of a frame mean is up to their decoders.
#pragma once

#include <d3d11_4.h>
#include <wrl/client.h>

#include <cstddef>
#include <cstdint>
#include <utility>
#include <vector>

#include "on_card.h"
#include "shape.h"

namespace hw_watch {

// Every function may throw Failure. After that, only the destructor may be called.
class Driver {
 public:
  // `profile` is Direct3D's name for the format.
  explicit Driver(const GUID& profile);

  // Whether it is ready for pictures like these, with room for so many.
  bool IsFor(const Shape& shape, uint32_t pictures) const {
    return decoder_ && shape == shape_ && pictures == views_.size();
  }
  // All earlier pictures are gone after this.
  void Prepare(const Shape& shape, uint32_t pictures);

  // Begins the frame whose picture goes to this place.
  void Begin(size_t place);

  // Gives the driver one kind of values.
  void Put(D3D11_VIDEO_DECODER_BUFFER_TYPE type, const void* data, size_t size);

  // The compressed parts of the frame, one after another, with zeros after the last. Gives the
  // size of all that.
  struct Part {
    const uint8_t* data;
    size_t size;
  };
  size_t PutCompressed(const std::vector<Part>& parts);

  // Decodes the frame and hands over its picture, which is only there during the call.
  void Finish(const TakePlanes& take);

 private:
  std::pair<uint8_t*, size_t> Open(D3D11_VIDEO_DECODER_BUFFER_TYPE type, size_t size);
  void Close(D3D11_VIDEO_DECODER_BUFFER_TYPE type, size_t size);

  const GUID profile_;
  const Microsoft::WRL::ComPtr<ID3D11Device> device_;
  Microsoft::WRL::ComPtr<ID3D11VideoDevice> video_;
  Microsoft::WRL::ComPtr<ID3D11VideoContext> context_;
  Microsoft::WRL::ComPtr<ID3D11VideoDecoder> decoder_;
  Microsoft::WRL::ComPtr<ID3D11Texture2D> texture_;
  std::vector<Microsoft::WRL::ComPtr<ID3D11VideoDecoderOutputView>> views_;
  // What the driver was given for this frame.
  std::vector<D3D11_VIDEO_DECODER_BUFFER_DESC> buffers_;
  ReadBack read_back_;
  Shape shape_;
  size_t place_ = 0;
};

}  // namespace hw_watch
