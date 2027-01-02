// What the decoders of both formats need from the graphics card.
#pragma once

#include <d3d11_4.h>
#include <wrl/client.h>

#include "shape.h"

namespace hw_watch {

// Whether this card decodes pictures of this size. `profile` is Direct3D's name for the format.
bool CanDecode(ID3D11Device* device, const GUID& profile, int width, int height);

// The first graphics card that decodes this format. Throws Failure if there is none.
Microsoft::WRL::ComPtr<ID3D11Device> FindCard(const GUID& profile);

// Gets decoded pictures out of the card's memory.
class ReadBack {
 public:
  // Waits until the card has decoded the picture. Throws Failure.
  void Read(ID3D11Device* device, ID3D11Texture2D* texture, UINT index, const Shape& shape,
            const TakePlanes& take);

 private:
  Microsoft::WRL::ComPtr<ID3D11Texture2D> readable_;
  UINT width_ = 0;
  UINT height_ = 0;
};

}  // namespace hw_watch
