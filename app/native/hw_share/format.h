// What the encoders can make, on Windows and Linux.
#pragma once

namespace hw_share {

enum class Format {
  // Every viewer can play it.
  kH264,
  // Sharper at the same bitrate, but only for viewers whose graphics card can decode it.
  kH265,
};

}  // namespace hw_share
