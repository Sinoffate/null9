#include "av1_decoder.h"

#include <windows.h>

#include <algorithm>
#include <utility>
#include <vector>

#include "av1_values.h"
#include "driver.h"
#include "failure.h"

namespace hw_watch::av1 {

namespace {

// One more than it keeps, for the picture that it decodes.
constexpr uint32_t kPictures = kPlaces + 1;

class DecoderImpl : public Decoder {
 public:
  void Decode(const SafeFrame& frame, const TakePlanes& take) override {
    if (!driver_.IsFor(frame.shape, kPictures)) {
      if (!frame.picture.is_key) throw Failure{E_UNEXPECTED, "a change without a key frame"};
      driver_.Prepare(frame.shape, kPictures);
    }
    // One that no place needs any more. A key frame needs none of them.
    uint8_t picture = 0;
    while (!frame.picture.is_key &&
           std::find(places_.begin(), places_.end(), picture) != places_.end()) {
      ++picture;
    }

    driver_.Begin(picture);
    const DXVA_PicParams_AV1 about = Describe(frame, picture, places_);
    driver_.Put(D3D11_VIDEO_DECODER_BUFFER_PICTURE_PARAMETERS, &about, sizeof(about));
    PutTiles(frame);
    driver_.Finish(take);
    for (size_t i = 0; i < places_.size(); ++i) {
      if (frame.picture.kept_in >> i & 1) places_[i] = picture;
    }
  }

 private:
  void PutTiles(const SafeFrame& frame) {
    std::vector<Driver::Part> parts;
    std::vector<DXVA_Tile_AV1> list;
    const size_t columns = frame.picture.tile_widths.size();
    size_t at = 0;
    for (const auto& tile : frame.tiles) {
      DXVA_Tile_AV1 about = {};
      about.DataOffset = static_cast<UINT>(at);
      about.DataSize = static_cast<UINT>(tile.size);
      about.row = static_cast<USHORT>(list.size() / columns);
      about.column = static_cast<USHORT>(list.size() % columns);
      about.anchor_frame = kNoPicture;
      parts.push_back({tile.data, tile.size});
      list.push_back(about);
      at += tile.size;
    }
    driver_.PutCompressed(parts);
    driver_.Put(D3D11_VIDEO_DECODER_BUFFER_SLICE_CONTROL, list.data(),
                list.size() * sizeof(list[0]));
  }

  Driver driver_{D3D11_DECODER_PROFILE_AV1_VLD_PROFILE0};
  // The filter begins with a key frame, which fills all of them.
  Places places_ = {};
};

}  // namespace

std::unique_ptr<Decoder> OpenDecoder() { return std::make_unique<DecoderImpl>(); }

}  // namespace hw_watch::av1
