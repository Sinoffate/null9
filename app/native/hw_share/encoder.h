// Encodes the pictures of a share on the graphics card, as H.264.
//
// There are two ways. NVENC is NVIDIA's own, and has presets that trade speed for quality.
// Media Foundation is a part of Windows. The makers' drivers add their encoders to it, so it
// works with AMD, Intel and NVIDIA cards alike, but offers fewer settings. Both find the
// encoder in the driver, so no code of the makers ships with Null9.
#pragma once

#include <d3d11.h>

#include <cstdint>
#include <memory>
#include <string>
#include <vector>

namespace hw_share {

// Thrown when Windows or a driver refuses something.
struct Failure {
  HRESULT code;
  const char* where;
};

inline void Check(HRESULT code, const char* where) {
  if (FAILED(code)) throw Failure{code, where};
}

struct Wanted {
  // Both must be even.
  int width;
  int height;
  int frame_rate;
  int kbps;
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

  // Where to draw the next picture, as NV12, or nullptr if the encoder can't keep up. Then
  // leave this picture out.
  virtual ID3D11Texture2D* Target() = 0;
  // Encodes what was drawn into the last Target().
  virtual void Send(int64_t time_us, bool is_key) = 0;
  // Gives the next frame that is done, in order. False if there is none yet.
  virtual bool Take(Frame* frame) = 0;
  // For the pictures from now on. False if the encoder can't change it while it runs.
  virtual bool SetBitrate(int kbps) = 0;
  // What its maker calls it.
  virtual const std::wstring& name() const = 0;
};

// NVIDIA's presets, from the fastest to the one with the best quality.
constexpr int kFastestPreset = 1;
constexpr int kBestPreset = 7;

// How NVENC spreads the bits before it encodes a picture. kOfPreset leaves it to the preset.
enum class Look { kOfPreset, kNone, kAtQuarter, kAtWhole };

struct NvencSettings {
  int preset = 5;
  // Tuned for quality instead of a low delay. We still leave out what would delay frames.
  bool is_for_quality = false;
  Look look = Look::kOfPreset;
  // Takes bits from busy parts, where errors are hard to see, for smooth ones. Text is busy.
  bool favors_smooth_parts = false;
  // Takes bits from what moves for what stays.
  bool favors_still_parts = false;
  // How many frames' worth of bits one frame may use. More makes the picture sharp sooner
  // after it changed completely, but such a frame takes longer to send.
  int frames_in_buffer = 6;
  // How many earlier pictures it may copy from, or 0 to leave that to the preset.
  int references = 0;
};

// Both open the encoder of the graphics card that `device` is on, or return nullptr if it has
// none that works. `failure` then says why, if there was one at all. `device` must be
// protected for use from several threads.
std::unique_ptr<Encoder> OpenNvenc(ID3D11Device* device, const Wanted& wanted,
                                   const NvencSettings& settings, Failure* failure);
std::unique_ptr<Encoder> OpenMediaFoundation(ID3D11Device* device, const Wanted& wanted,
                                             Failure* failure);

// Windows' own encoder, which runs on the processor. Only for tests, to compare with.
std::unique_ptr<Encoder> OpenOnProcessor(ID3D11Device* device, const Wanted& wanted);

}  // namespace hw_share
