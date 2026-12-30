// Stands in for WebRTC's file of this name in av1_steps_test.cc, with only what av1_steps.h uses.
#pragma once

#include <cstdint>
#include <memory>
#include <span>
#include <string>

#include "api/scoped_refptr.h"

namespace webrtc {

class TransformableFrameInterface {
 public:
  virtual ~TransformableFrameInterface() = default;
  virtual std::span<const uint8_t> GetData() const = 0;
  virtual void SetData(std::span<const uint8_t> data) = 0;
  virtual uint32_t GetSsrc() const = 0;
  virtual std::string GetMimeType() const = 0;
};

class TransformableVideoFrameInterface : public TransformableFrameInterface {
 public:
  virtual bool IsKeyFrame() const = 0;
};

class TransformedFrameCallback {
 public:
  virtual ~TransformedFrameCallback() = default;
  virtual void OnTransformedFrame(std::unique_ptr<TransformableFrameInterface> frame) = 0;
};

class FrameTransformerInterface {
 public:
  virtual ~FrameTransformerInterface() = default;
  virtual void Transform(std::unique_ptr<TransformableFrameInterface> frame) = 0;
  virtual void RegisterTransformedFrameCallback(scoped_refptr<TransformedFrameCallback>) {}
  virtual void RegisterTransformedFrameSinkCallback(scoped_refptr<TransformedFrameCallback>,
                                                    uint32_t) {}
  virtual void UnregisterTransformedFrameCallback() {}
  virtual void UnregisterTransformedFrameSinkCallback(uint32_t) {}
};

}  // namespace webrtc
