// Shows the video of flutter_webrtc with this. Part of its changed flutter_video_renderer.cc.
#pragma once

#include <flutter/plugin_registrar_windows.h>

#include <cstdio>
#include <memory>
#include <utility>

#include "flutter_video_renderer.h"
#include "newest.h"

namespace flutter_webrtc_plugin {

// Says which card Flutter draws with. The first video opens it, so that starting the app takes
// no longer. Call it before, on the same thread.
void ShowOnCard(IDXGIAdapter* adapter);

class CardVideoRenderer : public FlutterVideoRenderer {
 public:
  explicit CardVideoRenderer(std::shared_ptr<hw_show::Card> card) : newest_(std::move(card)) {}

  void OnFrame(scoped_refptr<RTCVideoFrame> frame) override {
    newest_.Put([frame](hw_show::Picture& picture) {
      const auto drawn = picture.Draw({frame->width(), frame->height(), frame->DataY(), frame->DataU(),
                           frame->DataV(), frame->StrideY(), frame->StrideU(), frame->StrideV()},
                          frame->rotation());
      std::fprintf(stderr, "DIAG draw %dx%d %d\n", frame->width(), frame->height(), (int)drawn.has_value()); std::fflush(stderr);
      return drawn;
    });
    // Tells the app about it, and Flutter that there is something new.
    FlutterVideoRenderer::OnFrame(frame);
  }

  const FlutterDesktopGpuSurfaceDescriptor* Obtain() {
    const hw_show::Shown shown = newest_.Take();
    std::fprintf(stderr, "DIAG take %p %d\n", (void*)shown.handle, shown.width); std::fflush(stderr);
    if (!shown.handle) return nullptr;
    descriptor_ = {};
    descriptor_.struct_size = sizeof(descriptor_);
    descriptor_.handle = shown.handle;
    descriptor_.width = descriptor_.visible_width = static_cast<size_t>(shown.width);
    descriptor_.height = descriptor_.visible_height = static_cast<size_t>(shown.height);
    descriptor_.format = kFlutterDesktopPixelFormatBGRA8888;
    return &descriptor_;
  }

 private:
  hw_show::Newest newest_;
  // Only for Flutter's thread.
  FlutterDesktopGpuSurfaceDescriptor descriptor_ = {};
};

}  // namespace flutter_webrtc_plugin
