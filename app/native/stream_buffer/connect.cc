// lib/call/kept_streams.dart uses this. README.md says what for.
#include "connect.h"

#include <algorithm>
#include <chrono>
#include <map>
#include <memory>
#include <mutex>
#include <utility>

#include "rtc_audio_track.h"
#include "rtc_encoded_video.h"
#include "rtc_video_track.h"
#include "stream_buffer.h"

#ifdef _WIN32
#define NULL9_EXPORT extern "C" __declspec(dllexport)
#else
#define NULL9_EXPORT extern "C" __attribute__((visibility("default"), used))
#endif

namespace {

using libwebrtc::RTCAudioTrack;
using libwebrtc::RTCEncodedVideo;
using libwebrtc::RTCEncodedVideoSink;
using libwebrtc::RTCMediaTrack;
using libwebrtc::RTCVideoTrack;
using libwebrtc::scoped_refptr;
using stream_buffer::Clock;
using stream_buffer::Format;
using stream_buffer::StreamBuffer;

using Buffer = std::shared_ptr<StreamBuffer>;

// Both run on WebRTC's threads.
class Pictures : public RTCEncodedVideoSink {
 public:
  explicit Pictures(Buffer buffer) : buffer_(std::move(buffer)) {}

  void OnFrame(const Frame& frame) override {
    Format format = Format::kVp8;
    switch (frame.codec) {
      case Codec::kVP8:
        break;
      case Codec::kH264:
        format = Format::kH264;
        break;
      case Codec::kH265:
        format = Format::kH265;
        break;
      case Codec::kAV1:
        format = Format::kAv1;
        break;
    }
    buffer_->AddPicture(format, frame.is_key, frame.width, frame.height, frame.rotation,
                        std::chrono::milliseconds(frame.ms_until_shown), frame.data, frame.size,
                        Clock::now());
  }

 private:
  const Buffer buffer_;
};

class StreamSound : public libwebrtc::AudioTrackSink {
 public:
  explicit StreamSound(Buffer buffer) : buffer_(std::move(buffer)) {}

  void OnData(const void* samples, int bits, int rate, size_t channels, size_t length) override {
    if (bits != 16) return;
    buffer_->AddSound(static_cast<const int16_t*>(samples), rate, static_cast<int>(channels),
                      length, Clock::now());
  }

 private:
  const Buffer buffer_;
};

struct Kept {
  explicit Kept(stream_buffer::Limits limits)
      : buffer(std::make_shared<StreamBuffer>(limits)), pictures(buffer) {}

  const Buffer buffer;

  // Only the main thread uses these.
  Pictures pictures;
  scoped_refptr<RTCMediaTrack> picture_track;
  RTCEncodedVideo* video = nullptr;
  scoped_refptr<RTCMediaTrack> sound_track;
  StreamSound* sound = nullptr;
};

std::mutex mutex;
int64_t last_id = 0;
// Never freed, because WebRTC may still run while the app exits.
auto& all = *new std::map<int64_t, std::shared_ptr<Kept>>();

std::shared_ptr<Kept> Find(int64_t id) {
  std::lock_guard<std::mutex> lock(mutex);
  const auto it = all.find(id);
  return it == all.end() ? nullptr : it->second;
}

}  // namespace

namespace null9 {

bool KeepTrack(int64_t id, scoped_refptr<RTCMediaTrack> track) {
  const auto kept = Find(id);
  if (kept == nullptr || track.get() == nullptr) return false;
  if (track->kind().std_string() == "video") {
    if (kept->video != nullptr) return false;
    kept->video = libwebrtc::TakeEncodedVideo(
        scoped_refptr<RTCVideoTrack>(static_cast<RTCVideoTrack*>(track.get())), &kept->pictures);
    if (kept->video == nullptr) return false;
    kept->picture_track = track;
    return true;
  }
  if (kept->sound != nullptr) return false;
  kept->sound = new StreamSound(kept->buffer);
  kept->sound_track = track;
  static_cast<RTCAudioTrack*>(track.get())->AddSink(kept->sound);
  return true;
}

void LookAfterKept(int64_t id) {
  const auto kept = Find(id);
  if (kept != nullptr && kept->buffer->WantsKeyFrame(Clock::now()) && kept->video != nullptr)
    kept->video->RequestKeyFrame();
}

void ForgetKept(int64_t id) {
  const auto kept = Find(id);
  if (kept == nullptr) return;
  kept->buffer->Stop();
  if (kept->video != nullptr) kept->video->Delete();
  kept->video = nullptr;
  // The sink is never freed, because WebRTC could still be using it. Its buffer is empty.
  if (kept->sound != nullptr)
    static_cast<RTCAudioTrack*>(kept->sound_track.get())->RemoveSink(kept->sound);
  std::lock_guard<std::mutex> lock(mutex);
  all.erase(id);
}

}  // namespace null9

// The app calls these three directly, on any thread, because they take effect at once.

NULL9_EXPORT int64_t null9_keep_begin(int64_t milliseconds, int64_t bytes) {
  if (milliseconds <= 0 || bytes <= 0) return 0;
  stream_buffer::Limits limits;
  // Before it is turned into smaller units, which could overflow.
  const auto longest =
      std::chrono::duration_cast<std::chrono::milliseconds>(stream_buffer::kLongest);
  // In brackets, because Windows has a macro with this name.
  limits.length = (std::min)(std::chrono::milliseconds(milliseconds), longest);
  limits.bytes = static_cast<size_t>(bytes);
  const auto kept = std::make_shared<Kept>(limits);
  std::lock_guard<std::mutex> lock(mutex);
  all[++last_id] = kept;
  return last_id;
}

// Empties it for good before this returns.
NULL9_EXPORT void null9_keep_stop(int64_t id) {
  if (const auto kept = Find(id)) kept->buffer->Stop();
}

// Writes how many bytes and pictures it holds, how many milliseconds those pictures last,
// and how many samples of sound there are in each channel. 0 if there is no such buffer.
NULL9_EXPORT int32_t null9_keep_read(int64_t id, int64_t* numbers) {
  const auto kept = Find(id);
  if (kept == nullptr) return 0;
  const auto now = kept->buffer->Copy(Clock::now());
  numbers[0] = static_cast<int64_t>(kept->buffer->bytes());
  numbers[1] = static_cast<int64_t>(now.pictures.size());
  numbers[2] = now.pictures.empty()
                   ? 0
                   : std::chrono::duration_cast<std::chrono::milliseconds>(
                         now.pictures.back().shown_at - now.pictures.front().shown_at)
                         .count();
  numbers[3] = 0;
  for (const auto& piece : now.sound) {
    if (piece->channels > 0)
      numbers[3] += static_cast<int64_t>(piece->samples.size()) / piece->channels;
  }
  return 1;
}
