// One moving picture that the graphics card turns into RGB, for Flutter to show.
#pragma once

#include <array>
#include <cstdint>
#include <memory>
#include <optional>

#include "card.h"

namespace hw_show {

// A picture as WebRTC hands it over (I420).
struct Planes {
  int width;
  int height;
  const uint8_t* y;
  const uint8_t* u;
  const uint8_t* v;
  int stride_y;
  int stride_u;
  int stride_v;
};

// Something that Flutter can open. Null while there is no picture.
struct Shown {
  HANDLE handle = nullptr;
  int width = 0;
  int height = 0;
};

// Whose thread draws.
enum class Thread {
  // May wait up to a second for the card.
  kOwn,
  // The whole app stands still meanwhile. So it gives up early, and does not even try while the
  // card is stuck or has to be opened anew.
  kFlutter,
};

class Picture {
 public:
  explicit Picture(std::shared_ptr<Card> card);
  ~Picture();
  Picture(const Picture&) = delete;
  Picture& operator=(const Picture&) = delete;

  // Turns the picture clockwise by 0, 90, 180 or 270 degrees, makes it RGB, and waits until the
  // card is done. Nothing if the card refuses. Call it from one thread at a time.
  //
  // What it gave before stays as it is for two more pictures, because Flutter may still be
  // drawing it.
  std::optional<Shown> Draw(const Planes& planes, int turn, Thread thread = Thread::kOwn) noexcept;

 private:
  struct Plane {
    // Who made it, because it is no good after the card was reset.
    std::shared_ptr<Tools> tools;
    Microsoft::WRL::ComPtr<ID3D11Texture2D> texture;
    Microsoft::WRL::ComPtr<ID3D11ShaderResourceView> view;
    int width = 0;
    int height = 0;
  };
  struct Target {
    std::shared_ptr<Tools> tools;
    Microsoft::WRL::ComPtr<ID3D11Texture2D> texture;
    Microsoft::WRL::ComPtr<ID3D11RenderTargetView> view;
    Shown shown;
  };

  static void Fill(const std::shared_ptr<Tools>& tools, Plane& plane, int width, int height,
                   const uint8_t* from, int stride);
  static void Prepare(const std::shared_ptr<Tools>& tools, Target& target, int width, int height);
  void Render(Tools& tools, const Target& target, int turn, DWORD longest_wait);

  const std::shared_ptr<Card> card_;
  std::array<Plane, 3> planes_;
  std::array<Target, 3> targets_;
  size_t next_ = 0;
  HANDLE done_ = nullptr;
};

}  // namespace hw_show
