// Encodes the pictures of a share on the graphics card, as H.264.
//
// It uses Media Foundation, a part of Windows. The makers' drivers add their encoders to it,
// so this works with NVIDIA, AMD and Intel cards, and ships no code of theirs.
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

// The encoder of the graphics card that `device` is on, or nullptr if it has none that works.
// `device` must be protected for use from several threads. `failure` says why the last one
// did not work, if there was one.
std::unique_ptr<Encoder> OpenOnCard(ID3D11Device* device, const Wanted& wanted, Failure* failure);

// Windows' own encoder, which runs on the processor. Only for tests, to compare with.
std::unique_ptr<Encoder> OpenOnProcessor(ID3D11Device* device, const Wanted& wanted);

}  // namespace hw_share
