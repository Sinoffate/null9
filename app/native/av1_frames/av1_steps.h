// Puts the steps of av1_frames.h around the media library's encryption.
//
// The share part and our build of the media library both use this file. It only hands frames on:
// the encryption itself, its keys and all other codecs stay as they are.
#pragma once

#include <map>
#include <memory>
#include <optional>
#include <string>
#include <utility>
#include <vector>

#include "api/frame_transformer_interface.h"
#include "api/scoped_refptr.h"
#include "av1_frames.h"
#include "rtc_base/synchronization/mutex.h"

namespace null9 {

class Av1Steps : public webrtc::FrameTransformerInterface,
                 public webrtc::TransformedFrameCallback {
 public:
  // `crypt` encrypts if this `sends`, and otherwise decrypts.
  Av1Steps(webrtc::scoped_refptr<webrtc::FrameTransformerInterface> crypt, bool sends)
      : crypt_(std::move(crypt)), sends_(sends) {}

  // From the encoder, or from the network.
  void Transform(std::unique_ptr<webrtc::TransformableFrameInterface> frame) override {
    if (!sends_ && IsAv1(*frame)) {
      const auto data = frame->GetData();
      const auto inner = Unwrap({data.data(), data.size()});
      if (!inner) return;
      // A copy, because SetData may overwrite what `inner` points to.
      const std::vector<uint8_t> encrypted(inner->data, inner->data + inner->size);
      frame->SetData(encrypted);
    }
    crypt_->Transform(std::move(frame));
  }

  // From the encryption.
  void OnTransformedFrame(std::unique_ptr<webrtc::TransformableFrameInterface> frame) override {
    webrtc::scoped_refptr<webrtc::TransformedFrameCallback> next;
    {
      webrtc::MutexLock lock(&mutex_);
      const auto one = next_of_.find(frame->GetSsrc());
      next = one == next_of_.end() ? next_ : one->second;
      if (!next) return;
      if (!sends_ && IsAv1(*frame)) {
        const auto data = frame->GetData();
        if (!gates_[frame->GetSsrc()].Pass({data.data(), data.size()})) return;
      }
    }
    if (sends_ && IsAv1(*frame)) {
      const bool is_key =
          static_cast<webrtc::TransformableVideoFrameInterface*>(frame.get())->IsKeyFrame();
      const auto data = frame->GetData();
      const std::vector<uint8_t> wrapped = Wrap({data.data(), data.size()}, is_key);
      frame->SetData(wrapped);
    }
    next->OnTransformedFrame(std::move(frame));
  }

  void RegisterTransformedFrameCallback(
      webrtc::scoped_refptr<webrtc::TransformedFrameCallback> next) override {
    {
      webrtc::MutexLock lock(&mutex_);
      next_ = std::move(next);
    }
    crypt_->RegisterTransformedFrameCallback(
        webrtc::scoped_refptr<webrtc::TransformedFrameCallback>(this));
  }

  void RegisterTransformedFrameSinkCallback(
      webrtc::scoped_refptr<webrtc::TransformedFrameCallback> next, uint32_t ssrc) override {
    {
      webrtc::MutexLock lock(&mutex_);
      next_of_[ssrc] = std::move(next);
    }
    crypt_->RegisterTransformedFrameSinkCallback(
        webrtc::scoped_refptr<webrtc::TransformedFrameCallback>(this), ssrc);
  }

  void UnregisterTransformedFrameCallback() override {
    crypt_->UnregisterTransformedFrameCallback();
    webrtc::MutexLock lock(&mutex_);
    next_ = nullptr;
  }

  void UnregisterTransformedFrameSinkCallback(uint32_t ssrc) override {
    crypt_->UnregisterTransformedFrameSinkCallback(ssrc);
    webrtc::MutexLock lock(&mutex_);
    next_of_.erase(ssrc);
    gates_.erase(ssrc);
  }

 private:
  static bool IsAv1(const webrtc::TransformableFrameInterface& frame) {
    const std::string name = frame.GetMimeType();
    constexpr char kName[] = "video/av1";
    if (name.size() != sizeof(kName) - 1) return false;
    for (size_t i = 0; i < name.size(); ++i) {
      const char letter = name[i];
      if ((letter >= 'A' && letter <= 'Z' ? letter + 32 : letter) != kName[i]) return false;
    }
    return true;
  }

  const webrtc::scoped_refptr<webrtc::FrameTransformerInterface> crypt_;
  const bool sends_;
  webrtc::Mutex mutex_;
  webrtc::scoped_refptr<webrtc::TransformedFrameCallback> next_;
  std::map<uint32_t, webrtc::scoped_refptr<webrtc::TransformedFrameCallback>> next_of_;
  std::map<uint32_t, Gate> gates_;
};

}  // namespace null9
