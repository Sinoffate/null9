// Tries the AV1 filter with random streams. README.md says how to run it.
#include <cstdlib>
#include <numeric>

#include "av1_filter.h"
#include "av1_units.h"

using hw_watch::Shape;
using hw_watch::Verdict;
using hw_watch::av1::Filter;
using hw_watch::av1::SafeFrame;

namespace {

void Need(bool is_right) {
  if (!is_right) std::abort();
}

// What the graphics card relies on.
void Check(const SafeFrame& frame, const uint8_t* data, size_t size) {
  const Shape& shape = frame.shape;
  Need(shape.width >= 16 && shape.width <= hw_watch::kLargestWidth);
  Need(shape.height >= 16 && shape.height <= hw_watch::kLargestHeight);
  Need(shape.coded_width == shape.width && shape.coded_height == shape.height);
  Need(shape.left == 0 && shape.top == 0);

  const auto& picture = frame.picture;
  const int block = frame.sequence.has_large_blocks ? 128 : 64;
  const auto covers = [&](const std::vector<uint16_t>& parts, int length) {
    for (const uint16_t part : parts) Need(part > 0);
    Need(std::accumulate(parts.begin(), parts.end(), 0) == (length + block - 1) / block);
  };
  covers(picture.tile_widths, shape.width);
  covers(picture.tile_heights, shape.height);
  Need(frame.tiles.size() == picture.tile_widths.size() * picture.tile_heights.size());
  Need(frame.tiles.size() <= hw_watch::av1::kMostTiles);
  Need(picture.tile_for_chances < frame.tiles.size());
  const uint8_t* end = data;
  for (const auto& tile : frame.tiles) {
    Need(tile.size > 0 && tile.data >= end);
    end = tile.data + tile.size;
    Need(end <= data + size);
  }

  Need(!picture.is_key || (picture.kept_in == 0xFF && picture.first_reference == 7));
  Need(picture.first_reference <= 7 && picture.interpolation <= 4);
  for (const uint8_t place : picture.references) Need(place < hw_watch::av1::kPlaces);
  for (const auto& segment : picture.segments.value) {
    Need(std::abs(segment[0]) <= 255);
    for (size_t i = 1; i < segment.size(); ++i) Need(std::abs(segment[i]) <= 63);
  }
  for (const uint8_t strength : picture.filter) Need(strength <= 63);
  for (const int8_t change : picture.filter_changes.by_reference) {
    Need(change >= -64 && change <= 63);
  }
  for (const uint8_t kind : picture.restoration) Need(kind <= 3);
  for (const uint32_t power : {picture.restoration_size_y, picture.restoration_size_uv}) {
    Need(power >= 5 && power <= 8);
  }
}

}  // namespace

extern "C" int LLVMFuzzerTestOneInput(const uint8_t* data, size_t size) {
  Filter filter;
  for (const auto& [frame, frame_size] : Av1FramesOf(data, size)) {
    SafeFrame safe;
    if (filter.Pass(frame, frame_size, &safe) == Verdict::kGive) Check(safe, frame, frame_size);
  }
  return 0;
}
