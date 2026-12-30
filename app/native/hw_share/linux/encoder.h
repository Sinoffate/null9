// Encodes the pictures of a share on the graphics card under Linux, as H.264, H.265 or AV1.
//
// There are two ways. NVENC is NVIDIA's own, as on Windows. VA-API is what the drivers of AMD
// and Intel offer. Both come with the driver, are only loaded when they are there, and nothing
// of the makers ships with Null9.
#pragma once

#include <chrono>
#include <cstdint>
#include <memory>
#include <string>
#include <vector>

#include "../format.h"

namespace hw_share {

// Thrown when the system or a driver refuses something.
struct Failure {
  // The driver's own number, or an errno.
  int code;
  const char* where;
};

struct Wanted {
  // Both must be even.
  int width;
  int height;
  int frame_rate;
  int kbps;
  Format format = Format::kH264;
};

// Where to put a picture, as NV12: the brightness, and then the two colors side by side at half
// the size. It can be slow to read.
struct Planes {
  uint8_t* y;
  int y_stride;
  uint8_t* uv;
  int uv_stride;
};

struct Frame {
  // Each part begins with 0, 0, 0, 1 or 0, 0, 1. A key frame has its parameter sets.
  std::vector<uint8_t> data;
  bool is_key;
  int64_t time_us;
  // From Send() until the encoder was done.
  int64_t took_us;
};

// Use it from one thread at a time. Every function may throw Failure. After that, only the
// destructor may be called, and the share has to go on without the graphics card.
class Encoder {
 public:
  virtual ~Encoder() = default;

  // Says where to write the next picture. False if the encoder can't keep up. Then leave this
  // picture out. After true, Send() has to follow.
  virtual bool Target(Planes* planes) = 0;
  // Encodes what was written into the last Target().
  virtual void Send(int64_t time_us, bool is_key) = 0;
  // Gives the next frame that is done, in order. False if there is none after `patience`.
  virtual bool Take(Frame* frame, std::chrono::microseconds patience) = 0;
  // For the pictures from now on. False if the encoder can't change it while it runs.
  virtual bool SetBitrate(int kbps) = 0;
  // What its maker calls it.
  virtual const std::string& name() const = 0;
};

// NVIDIA's presets, from the fastest to the one with the best quality.
constexpr int kFastestPreset = 1;
constexpr int kBestPreset = 5;

// Both open the first graphics card that can encode this, or return nullptr if there is none.
// `failure` then says why, if there was a reason. VA-API only makes H.264 so far.
std::unique_ptr<Encoder> OpenNvenc(const Wanted& wanted, int preset, Failure* failure);
std::unique_ptr<Encoder> OpenVaapi(const Wanted& wanted, Failure* failure);

// The same with one device, such as /dev/dri/renderD128.
std::unique_ptr<Encoder> OpenVaapiOn(const std::string& device, const Wanted& wanted,
                                     Failure* failure);

}  // namespace hw_share
