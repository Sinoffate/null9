// What card.rs next to it calls to encode on the graphics card.
//
// No exception may leave these functions, because Rust can't catch it.
#include <algorithm>
#include <cstddef>
#include <cstdint>
#include <memory>

#include "encoder.h"

namespace {

// The numbers are the same in card.rs.
enum Null9Encoder : int32_t { kNvenc = 1, kOtherCard = 2 };
// As number_of in ../mod.rs.
enum Null9Format : int32_t { kH264 = 0, kH265 = 1, kAv1 = 2 };
enum Null9Answer : int32_t { kYes = 0, kNotNow = 1, kFailed = 2 };

hw_share::Format FormatOf(int32_t format) {
  switch (format) {
    case kH265:
      return hw_share::Format::kH265;
    case kAv1:
      return hw_share::Format::kAv1;
    default:
      return hw_share::Format::kH264;
  }
}

template <typename Part>
Null9Answer Try(Part part) {
  try {
    return part() ? kYes : kNotNow;
  } catch (...) {
    return kFailed;
  }
}

}  // namespace

extern "C" {

struct Null9Wanted {
  int32_t encoder;
  int32_t width;
  int32_t height;
  int32_t frame_rate;
  int32_t kbps;
  // From 1 to 5, only for NVENC.
  int32_t preset;
  int32_t format;
};

struct Null9Planes {
  uint8_t* y;
  uint8_t* uv;
  int32_t y_stride;
  int32_t uv_stride;
};

struct Null9Frame {
  const uint8_t* data;
  size_t length;
  int64_t time;
};

struct Null9Card {
  std::unique_ptr<hw_share::Encoder> encoder;
  // The last one that was taken.
  hw_share::Frame frame;
};

// Null if no graphics card can encode this.
Null9Card* null9_card_open(const Null9Wanted* wanted) {
  try {
    const hw_share::Wanted size = {wanted->width, wanted->height, wanted->frame_rate,
                                   wanted->kbps, FormatOf(wanted->format)};
    hw_share::Failure failure = {};
    const int preset =
        std::clamp<int>(wanted->preset, hw_share::kFastestPreset, hw_share::kBestPreset);
    auto encoder = wanted->encoder == kNvenc ? hw_share::OpenNvenc(size, preset, &failure)
                                             : hw_share::OpenVaapi(size, &failure);
    return encoder ? new Null9Card{std::move(encoder), {}} : nullptr;
  } catch (...) {
    return nullptr;
  }
}

void null9_card_close(Null9Card* card) { delete card; }

// After kYes, null9_card_send has to follow. After kFailed from any of these, only
// null9_card_close may.
Null9Answer null9_card_target(Null9Card* card, Null9Planes* planes) {
  return Try([&] {
    hw_share::Planes target = {};
    if (!card->encoder->Target(&target)) return false;
    *planes = {target.y, target.uv, target.y_stride, target.uv_stride};
    return true;
  });
}

Null9Answer null9_card_send(Null9Card* card, int64_t time, bool is_key) {
  return Try([&] {
    card->encoder->Send(time, is_key);
    return true;
  });
}

// The frame stays there until the next call for this card.
Null9Answer null9_card_take(Null9Card* card, int64_t patience_us, Null9Frame* frame) {
  return Try([&] {
    if (!card->encoder->Take(&card->frame, std::chrono::microseconds(patience_us))) return false;
    *frame = {card->frame.data.data(), card->frame.data.size(), card->frame.time_us};
    return true;
  });
}

Null9Answer null9_card_bitrate(Null9Card* card, int32_t kbps) {
  return Try([&] { return card->encoder->SetBitrate(kbps); });
}
}
