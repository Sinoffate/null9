// Fills a StreamBuffer from tracks that the app receives. Compiled into flutter_webrtc's
// library, and only with our own build of WebRTC, which hands over encoded pictures.
#pragma once

#include <cstdint>

#include "rtc_media_track.h"

namespace null9 {

// Lets a track into the buffer `id`, which null9_keep_begin() gave out: its picture, or the
// sound that goes along. Each only once. False if that buffer has it already, or if the
// track can't be used. After null9_keep_stop(), nothing happens.
//
// Call this and the two below on the app's main thread.
bool KeepTrack(int64_t id, libwebrtc::scoped_refptr<libwebrtc::RTCMediaTrack> track);

// Asks the sender for a key frame if the buffer needs one. Call it about every second.
void LookAfterKept(int64_t id);

// Lets go of the tracks, and of the buffer.
void ForgetKept(int64_t id);

}  // namespace null9
