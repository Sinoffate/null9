// What the encoders can make, on Windows and Linux.
#pragma once

namespace hw_share {

enum class Format {
  // Every viewer can play it.
  kH264,
  // Sharper at the same bitrate, but only for viewers whose graphics card can decode it.
  kH265,
  // Also sharper, and a viewer's processor can decode it. Only newer graphics cards make it.
  kAv1,
};

inline const char* NameOf(Format format) {
  switch (format) {
    case Format::kH265:
      return "H.265";
    case Format::kAv1:
      return "AV1";
    default:
      return "H.264";
  }
}

}  // namespace hw_share
