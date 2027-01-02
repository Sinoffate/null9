// Puts the guard between a camera and WebRTC.
//
// flutter_webrtc offers this place only to C++.

#include <string>

#include <flutter_webrtc/flutter_web_r_t_c_plugin.h>

#include "flutter_webrtc.h"
#include "guard.h"

#ifdef _WIN32
#define EXPORT extern "C" __declspec(dllexport)
#else
#define EXPORT extern "C" __attribute__((visibility("default")))
#endif

using camera_background::Guard;
using camera_background::PictureFunction;
using flutter_webrtc_plugin::FlutterWebRTCBase;

namespace {

FlutterWebRTCBase* WebRtc() {
#ifdef _WIN32
  return FlutterWebRTCPluginSharedInstance();
#else
  return flutter_webrtc_plugin_get_shared_instance();
#endif
}

// flutter_webrtc has no way to make a track out of pictures. This reaches what it would need.
struct Inside : FlutterWebRTCBase {
  static auto& Factory(FlutterWebRTCBase* webrtc) {
    return webrtc->*&Inside::factory_;
  }
  static auto& Streams(FlutterWebRTCBase* webrtc) {
    return webrtc->*&Inside::local_streams_;
  }
  static auto& Tracks(FlutterWebRTCBase* webrtc) {
    return webrtc->*&Inside::local_tracks_;
  }
};

}  // namespace

// Call all of these on the main thread, like everything in flutter_webrtc.

// Gives null if the track is not there. Then its picture is not guarded.
EXPORT Guard* camera_background_attach(const char* track_id,
                                       PictureFunction picture,
                                       const void* behind) {
  auto* webrtc = WebRtc();
  if (webrtc == nullptr) return nullptr;
  auto* guard = new Guard(picture, behind);
  if (webrtc->AddVideoProcessor(track_id, guard)) return guard;
  delete guard;
  return nullptr;
}

// Call this only after the camera has stopped. Afterwards nothing uses `behind` any more.
EXPORT void camera_background_detach(Guard* guard, const char* track_id) {
  // Waits for a picture that is on its way. Does nothing if the track has gone already.
  if (auto* webrtc = WebRtc()) webrtc->RemoveVideoProcessor(track_id, guard);
  delete guard;
}

// Makes a stream named `id` with the same camera, and `behind` in it.
EXPORT bool camera_background_look(Guard* guard, const void* behind,
                                   const char* id) {
  auto* webrtc = WebRtc();
  if (webrtc == nullptr) return false;
  auto& factory = Inside::Factory(webrtc);
  if (factory.get() == nullptr) return false;
  auto source = factory->CreateCustomVideoSource(
      id, libwebrtc::RTCMediaConstraints::Create());
  if (source.get() == nullptr) return false;
  auto track = factory->CreateVideoTrack(source, id);
  auto stream = factory->CreateStream(id);
  if (track.get() == nullptr || stream.get() == nullptr) return false;
  stream->AddTrack(track);
  Inside::Streams(webrtc)[id] = stream;
  Inside::Tracks(webrtc)[id] = track;
  guard->Look(behind, source);
  return true;
}

EXPORT void camera_background_end_look(Guard* guard) { guard->EndLook(); }

EXPORT void camera_background_use_look(Guard* guard) { guard->UseLook(); }
