// What our apps do to a frame of AV1 before WebRTC sends it, and after it arrived.
//
// WebRTC reads an AV1 frame to cut it into packets, but only after the frame was encrypted. So
// `Wrap` puts the encrypted frame, unchanged, into one unit with a fixed header, which WebRTC and
// the media server can read. `Unwrap` takes it out before it is decrypted. Neither knows a key.
//
// `Gate` looks at decrypted frames before the decoder does, because anyone in the call can send
// them. It only lets through the narrow kind of AV1 that our own shares have.
//
// Numbers in brackets are sections of the AV1 specification.
#pragma once

#include <cstddef>
#include <cstdint>
#include <optional>
#include <vector>

namespace null9 {

// Bytes that belong to someone else.
struct Bytes {
  const uint8_t* data;
  size_t size;
};

namespace av1 {

// The kinds of units, called OBUs (6.2.2).
constexpr int kSequenceHeader = 1;
constexpr int kFrameHeader = 3;
constexpr int kTileGroup = 4;
constexpr int kFrame = 6;

// The first byte of a unit that says how long it is.
constexpr uint8_t FirstByte(int kind) { return static_cast<uint8_t>(kind << 3 | 2); }

// In front of each key frame, a header of a video that says nothing. The media server looks for it
// to find out where a viewer can start.
constexpr uint8_t kStart[] = {FirstByte(kSequenceHeader), 1, 0};

// The first byte in our unit. The media server takes it for the start of a frame that is shown:
// a key frame, or one that builds on others (5.9.2).
constexpr uint8_t kIsKey = 0x10;
constexpr uint8_t kIsOther = 0x30;

// As large as the largest pictures that a share has.
constexpr uint32_t kLongestSide = 4096;
constexpr uint32_t kMostPixels = 4096 * 2304;

// Reads a length (4.10.5) and moves `at` behind it. Nothing if it is cut off, or longer than any
// frame.
inline std::optional<size_t> ReadLength(Bytes bytes, size_t* at) {
  size_t length = 0;
  for (int i = 0; i < 4; ++i) {
    if (*at >= bytes.size) return std::nullopt;
    const uint8_t byte = bytes.data[(*at)++];
    length |= static_cast<size_t>(byte & 127) << (7 * i);
    if (!(byte & 128)) return length;
  }
  return std::nullopt;
}

// Reads single bits. After the end, it gives zeros and `is_over` is true.
class Bits {
 public:
  explicit Bits(Bytes bytes) : bytes_(bytes) {}

  uint32_t Take(int count) {
    uint32_t value = 0;
    for (; count > 0; --count) {
      const size_t byte = at_ / 8;
      if (byte >= bytes_.size) {
        is_over_ = true;
        return 0;
      }
      value = value << 1 | (bytes_.data[byte] >> (7 - at_ % 8) & 1);
      ++at_;
    }
    return value;
  }

  bool is_over() const { return is_over_; }

 private:
  const Bytes bytes_;
  size_t at_ = 0;
  bool is_over_ = false;
};

}  // namespace av1

// The encrypted frame as WebRTC can send it.
inline std::vector<uint8_t> Wrap(Bytes frame, bool is_key) {
  std::vector<uint8_t> out;
  out.reserve(frame.size + 16);
  if (is_key) out.insert(out.end(), av1::kStart, av1::kStart + sizeof(av1::kStart));
  out.push_back(av1::FirstByte(av1::kFrame));
  size_t length = frame.size + 1;
  for (; length > 127; length >>= 7) out.push_back(static_cast<uint8_t>(length | 128));
  out.push_back(static_cast<uint8_t>(length));
  out.push_back(is_key ? av1::kIsKey : av1::kIsOther);
  out.insert(out.end(), frame.data, frame.data + frame.size);
  return out;
}

// The encrypted frame inside what `Wrap` made. It points into `bytes`. Nothing if one byte is not
// as `Wrap` writes it.
inline std::optional<Bytes> Unwrap(Bytes bytes) {
  size_t at = 0;
  bool is_key = bytes.size >= sizeof(av1::kStart);
  for (size_t i = 0; is_key && i < sizeof(av1::kStart); ++i) {
    is_key = bytes.data[i] == av1::kStart[i];
  }
  if (is_key) at = sizeof(av1::kStart);
  if (at >= bytes.size || bytes.data[at++] != av1::FirstByte(av1::kFrame)) return std::nullopt;
  const size_t length_at = at;
  const auto length = av1::ReadLength(bytes, &at);
  if (!length || *length < 2 || *length != bytes.size - at) return std::nullopt;
  // The same length can be written with more bytes than it needs.
  if (at - length_at > 1 && bytes.data[at - 1] == 0) return std::nullopt;
  if (bytes.data[at++] != (is_key ? av1::kIsKey : av1::kIsOther)) return std::nullopt;
  return Bytes{bytes.data + at, bytes.size - at};
}

// Follows one video. Main profile, 8 bits and 4:2:0, in one layer, no larger than our shares, and
// each frame is shown at once and alone.
class Gate {
 public:
  // Whether the decoder may have this frame.
  bool Pass(Bytes frame) {
    bool has_header = false;
    bool has_tiles = false;
    size_t at = 0;
    while (at < frame.size) {
      const uint8_t first = frame.data[at++];
      const int kind = first >> 3 & 15;
      // No layers, and it says how long it is.
      if (first != av1::FirstByte(kind)) return false;
      const auto length = av1::ReadLength(frame, &at);
      if (!length || *length > frame.size - at) return false;
      const Bytes unit{frame.data + at, *length};
      at += *length;
      switch (kind) {
        case av1::kSequenceHeader:
          if (has_header) return false;
          video_ = ReadVideo(unit);
          if (!video_) return false;
          break;
        case av1::kFrame:
        case av1::kFrameHeader:
          if (has_header || !video_ || !IsShown(unit)) return false;
          has_header = true;
          has_tiles = kind == av1::kFrame;
          break;
        case av1::kTileGroup:
          if (!has_header) return false;
          has_tiles = true;
          break;
        default:
          return false;
      }
    }
    return has_tiles;
  }

 private:
  // What the headers of frames depend on. 2 means that each frame says it.
  struct Video {
    uint32_t screen_tools;
    uint32_t whole_steps;
  };

  // The header of a video (5.5). Nothing if we don't take such videos.
  static std::optional<Video> ReadVideo(Bytes unit) {
    av1::Bits bits(unit);
    // The profile, and that it is not a single picture.
    if (bits.Take(3) != 0 || bits.Take(2) != 0) return std::nullopt;
    // Without times for a decoder's buffer.
    if (bits.Take(1) != 0) return std::nullopt;
    const bool has_delay = bits.Take(1);
    // One operating point, for the only layer.
    if (bits.Take(5) != 0 || bits.Take(12) != 0) return std::nullopt;
    const uint32_t level = bits.Take(5);
    if (level > 7) bits.Take(1);
    if (has_delay && bits.Take(1)) bits.Take(4);

    const int width_bits = static_cast<int>(bits.Take(4)) + 1;
    const int height_bits = static_cast<int>(bits.Take(4)) + 1;
    const uint32_t width = bits.Take(width_bits) + 1;
    const uint32_t height = bits.Take(height_bits) + 1;
    if (width > av1::kLongestSide || height > av1::kLongestSide ||
        width * height > av1::kMostPixels) {
      return std::nullopt;
    }
    // Without numbers for frames.
    if (bits.Take(1) != 0) return std::nullopt;
    bits.Take(3);  // Large blocks, and two ways to guess from within the picture.
    bits.Take(4);  // Four ways to guess from other pictures.
    const bool has_order = bits.Take(1);
    if (has_order) bits.Take(2);
    Video video = {};
    video.screen_tools = bits.Take(1) ? 2 : bits.Take(1);
    video.whole_steps = 2;
    if (video.screen_tools > 0 && !bits.Take(1)) video.whole_steps = bits.Take(1);
    if (has_order) bits.Take(3);
    bits.Take(3);  // Larger pictures from smaller ones, and two filters.

    // The colors (5.5.2): 8 bits, and not only gray.
    if (bits.Take(2) != 0) return std::nullopt;
    if (bits.Take(1)) {
      const uint32_t primaries = bits.Take(8);
      const uint32_t transfer = bits.Take(8);
      const uint32_t matrix = bits.Take(8);
      // This one means full colors, without saying so.
      if (primaries == 1 && transfer == 13 && matrix == 0) return std::nullopt;
    }
    bits.Take(1);  // The range.
    bits.Take(2);  // Where the colors are.
    bits.Take(2);  // Separate steps for the colors, and film grain.
    if (bits.is_over()) return std::nullopt;
    return video;
  }

  // Whether this is the header (5.9.2) of a frame that is shown, in the size of the video.
  bool IsShown(Bytes unit) const {
    av1::Bits bits(unit);
    // It does not show an earlier one again.
    if (bits.Take(1) != 0) return false;
    const uint32_t kind = bits.Take(2);
    constexpr uint32_t kKey = 0;
    constexpr uint32_t kInter = 1;
    if (kind != kKey && kind != kInter) return false;
    if (bits.Take(1) != 1) return false;
    if (kind != kKey) bits.Take(1);  // Whether it stands more errors.
    bits.Take(1);                    // Whether it learns.
    const uint32_t screen_tools = video_->screen_tools == 2 ? bits.Take(1) : video_->screen_tools;
    if (screen_tools && video_->whole_steps == 2) bits.Take(1);
    const bool has_own_size = bits.Take(1);
    return !has_own_size && !bits.is_over();
  }

  std::optional<Video> video_;
};

}  // namespace null9
