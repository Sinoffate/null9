// What the app and the program that decodes have in common: one block of memory.
//
// They take turns. The app writes a frame and wakes the program, which writes its answer and
// the picture and wakes the app. The app starts by waiting for the program's first answer.
#pragma once

#include <cstddef>
#include <cstdint>

#include "shape.h"

namespace hw_watch {

// What the app tells the program to decode.
constexpr wchar_t kH264[] = L"card";
constexpr wchar_t kH265[] = L"card-h265";
constexpr wchar_t kAv1[] = L"card-av1";

// Larger than any frame that our encoders make. The processor decodes the others.
constexpr size_t kLargestFrame = 4 * 1024 * 1024;
// As NV12: the brightness, and then both colors in turns, without anything between the rows.
constexpr size_t kLargestPicture =
    static_cast<size_t>(kLargestWidth) * kLargestHeight * 3 / 2;

enum class Reply : uint32_t {
  // At the start: ready. After a frame: here is its picture.
  kDone = 1,
  kNeedsKeyFrame = 2,
  // This stream is not for the graphics card.
  kUnfit = 3,
  // The graphics card or its driver can't do it.
  kFailed = 4,
};

struct Shared {
  // From the app.
  uint32_t frame_size;
  // From the program. The app believes none of it before it has checked it.
  uint32_t reply;
  int32_t width;
  int32_t height;
  // For kFailed, only to tell people.
  int32_t failure;
  char failed_at[44];
  uint8_t frame[kLargestFrame];
  uint8_t picture[kLargestPicture];
};

// How many bytes a row of brightness or of colors has.
constexpr int RowBytes(int width) { return (width + 1) / 2 * 2; }

}  // namespace hw_watch
