// Pictures of a shared screen or window for as long as it is on an HDR screen.
//
// flutter_webrtc asks Windows for ordinary pictures. On an HDR screen, Windows cuts off
// everything brighter than 80 nits to make them, so even an ordinary white page is far
// over the limit and the share looks washed out. This asks for the HDR picture instead,
// and converts it itself.
#pragma once

#include <chrono>
#include <cstdint>
#include <functional>
#include <memory>
#include <optional>

#include "planes.h"

namespace hdr_share {

enum class Answer {
  // It is not on an HDR screen and that matters, or this can't capture it. Use the ordinary
  // picture.
  kUseOrdinary,
  // The first picture has not come yet.
  kWait,
  // Nothing has changed since the last picture.
  kSame,
  kNew,
};

struct Place {
  double across;
  double down;
};

// The edges of what is captured, in real pixels of the whole desktop.
struct Bounds {
  int32_t left;
  int32_t top;
  int32_t right;
  int32_t bottom;
};

// Use it from one thread at a time.
class HdrShare {
 public:
  virtual ~HdrShare() = default;

  // Gives the newest picture to `take` if the answer is kNew. Never throws, unless `take`
  // does.
  virtual Answer Next(const std::function<void(const Planes&)>& take) = 0;
  // The same, but the picture stays on the graphics card. It is there until the next call.
  // When its device changes, the one before it is of no more use.
  virtual Answer NextOnCard(const std::function<void(const OnCard&)>& take) = 0;
  // Gives the last picture once more. False if it is gone, or there was none yet.
  virtual bool Again(const std::function<void(const Planes&)>& take) = 0;
  // After kSame, waits until there may be a newer picture. False if none came for so long, which
  // is counted in whole milliseconds.
  virtual bool WaitForNew(std::chrono::microseconds patience) = 0;

  // Forgets every picture and captures anew, still the same screen or window. The next picture is
  // from after this, even if nothing moves.
  virtual void Renew() = 0;

  // Where the mouse is in what is captured, from 0 to 1 across and down. Nothing while it is hidden
  // or outside.
  virtual std::optional<Place> Mouse() const = 0;

  // Where what is captured lies on the desktop. Nothing if Windows does not say.
  virtual std::optional<Bounds> Lies() const = 0;

  // Windows' code for why it last failed, or 0.
  virtual int32_t failure() const = 0;
};

struct Options {
  bool with_cursor = true;
  // For tests, on computers without an HDR screen. If it is not 0, this also steps in there,
  // as if the screen could show this many nits, with white at 80.
  float test_peak = 0;
  // Also gives the pictures of ordinary screens, exactly as they are.
  bool on_every_screen = false;
  // How many pictures in a second will be asked for, or 0 to leave it to Windows. By itself,
  // Windows can give fewer than 60 from a screen that shows more.
  int frame_rate = 0;
};

// `window` is an HWND.
std::unique_ptr<HdrShare> ForWindow(intptr_t window, Options options);
// `number` is the screen's number in flutter_webrtc's list.
std::unique_ptr<HdrShare> ForScreen(int number, Options options);

}  // namespace hdr_share
