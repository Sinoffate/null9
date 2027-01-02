# Fixes two crashes and a freeze in flutter_webrtc 1.8.0, gives resent voice time to arrive,
# keeps the full range of voices and the volume of other programs on Windows, makes shares
# of HDR screens look right there, and adds a track for the sound of a share. It also adds
# what the soundboard, recording, placing people, a second sound device and changing networks in a
# call need, and shows video with less work on Windows.
#
# This compiles changed copies of five files, or seven on Windows, and leaves the package as
# it is. With any other version of those files, the build stops here. Then check whether
# flutter_webrtc has fixed this itself. If it has, remove this file and the lines that include it.

get_target_property(webrtc_folder flutter_webrtc_plugin SOURCE_DIR)

# Both take the folder as a last argument if it is not the usual one.
set(usual_folder "../common/cpp/src/")

function(read_original name expected_hash)
  set(folder "${usual_folder}")
  if(ARGC GREATER 2)
    set(folder "${ARGV2}")
  endif()
  file(READ "${webrtc_folder}/${folder}${name}" code)
  string(REPLACE "\r\n" "\n" code "${code}")
  string(SHA256 hash "${code}")
  if(NOT hash STREQUAL expected_hash)
    message(FATAL_ERROR "flutter_webrtc has changed. Read ${CMAKE_CURRENT_LIST_FILE}")
  endif()
  set(code "${code}" PARENT_SCOPE)
endfunction()

function(replace_code old new)
  string(FIND "${code}" "${old}" place)
  if(place EQUAL -1)
    message(FATAL_ERROR "Not found in flutter_webrtc: ${old}")
  endif()
  string(REPLACE "${old}" "${new}" code "${code}")
  set(code "${code}" PARENT_SCOPE)
endfunction()

function(compile_instead name)
  set(original "${usual_folder}${name}")
  if(ARGC GREATER 1)
    set(original "${ARGV1}${name}")
  endif()
  set(fixed "${CMAKE_CURRENT_BINARY_DIR}/fixed_${name}")
  file(CONFIGURE OUTPUT "${fixed}" CONTENT "${code}" @ONLY)
  get_target_property(sources flutter_webrtc_plugin SOURCES)
  if(NOT original IN_LIST sources)
    message(FATAL_ERROR "flutter_webrtc no longer compiles ${original}")
  endif()
  list(REMOVE_ITEM sources "${original}")
  set_target_properties(flutter_webrtc_plugin PROPERTIES SOURCES "${sources};${fixed}")
endfunction()

# The crash, as issue 183 describes. WebRTC's own thread changes the lists of received
# tracks and streams while the app's main thread looks things up in them, without a lock.
# The app then crashes if it uses something that is just going away. Issue 199 is the same
# fault in the lists of tracks that each received stream has, inside WebRTC's library.
read_original(flutter_peerconnection.cc
  65dd7c9d12559ebe3d09e9c46dd3cfb1136b0d4747b1d0d1dd3fc5fe2f573c42)

replace_code([[
namespace flutter_webrtc_plugin {
]] [[
#include "base/refcountedobject.h"

namespace flutter_webrtc_plugin {

namespace {

// Guards every remote_tracks_ and remote_streams_, and the two lists below. Never let go
// of a track or stream while holding it: that can wait for WebRTC's thread, which may be
// waiting for this lock.
std::mutex received_mutex;

// What was removed or replaced. The main thread may still be using it, so it lets go of
// it itself, at its next lookup. Never freed, because WebRTC may be gone by the time the
// app exits.
auto& ended_tracks = *new std::vector<scoped_refptr<RTCMediaTrack>>();
auto& ended_streams = *new std::vector<scoped_refptr<RTCMediaStream>>();

template <typename T>
void End(std::map<std::string, scoped_refptr<T>>& received,
         std::vector<scoped_refptr<T>>& ended,
         const std::string& id) {
  auto it = received.find(id);
  if (it == received.end())
    return;
  ended.push_back(it->second);
  received.erase(it);
}

// A received stream as it was at one moment. WebRTC's library changes the lists in its
// own streams on its thread, without a lock. So only that thread may read those, and the
// main thread gets this instead.
class StreamCopy : public RTCMediaStream {
 public:
  StreamCopy(const scoped_refptr<RTCMediaStream>& stream,
             const std::string& without_track = "")
      : label_(stream->label()), id_(stream->id()) {
    for (const auto& track : stream->audio_tracks().std_vector()) {
      if (track->id().std_string() != without_track)
        audio_tracks_.push_back(track);
    }
    for (const auto& track : stream->video_tracks().std_vector()) {
      if (track->id().std_string() != without_track)
        video_tracks_.push_back(track);
    }
  }

  // Only the other person can change what they send.
  bool AddTrack(scoped_refptr<RTCAudioTrack>) override { return false; }
  bool AddTrack(scoped_refptr<RTCVideoTrack>) override { return false; }
  bool RemoveTrack(scoped_refptr<RTCAudioTrack>) override { return false; }
  bool RemoveTrack(scoped_refptr<RTCVideoTrack>) override { return false; }

  vector<scoped_refptr<RTCAudioTrack>> audio_tracks() override {
    return audio_tracks_;
  }
  vector<scoped_refptr<RTCVideoTrack>> video_tracks() override {
    return video_tracks_;
  }
  vector<scoped_refptr<RTCMediaTrack>> tracks() override {
    std::vector<scoped_refptr<RTCMediaTrack>> tracks;
    for (const auto& track : audio_tracks_)
      tracks.push_back(track);
    for (const auto& track : video_tracks_)
      tracks.push_back(track);
    return tracks;
  }
  scoped_refptr<RTCAudioTrack> FindAudioTrack(const string id) override {
    for (const auto& track : audio_tracks_) {
      if (track->id().std_string() == id.std_string())
        return track;
    }
    return nullptr;
  }
  scoped_refptr<RTCVideoTrack> FindVideoTrack(const string id) override {
    for (const auto& track : video_tracks_) {
      if (track->id().std_string() == id.std_string())
        return track;
    }
    return nullptr;
  }
  const string label() override { return label_; }
  const string id() override { return id_; }

 private:
  const string label_;
  const string id_;
  std::vector<scoped_refptr<RTCAudioTrack>> audio_tracks_;
  std::vector<scoped_refptr<RTCVideoTrack>> video_tracks_;
};

using Streams = std::map<std::string, scoped_refptr<RTCMediaStream>>;

// These two need the lock, and run on WebRTC's thread.
void KeepCopy(Streams& streams, const scoped_refptr<RTCMediaStream>& stream) {
  const std::string id = stream->id().std_string();
  End(streams, ended_streams, id);
  streams[id] = new RefCountedObject<StreamCopy>(stream);
}

void TakeOut(Streams& streams, const std::string& track_id) {
  for (auto& known : streams) {
    ended_streams.push_back(known.second);
    known.second = new RefCountedObject<StreamCopy>(known.second, track_id);
  }
}

}  // namespace
]])

# In both OnAddTrack and OnTrack.
replace_code([[
    remote_tracks_[track->id().std_string()] = track;
]] [[
    const std::string id = track->id().std_string();
    std::lock_guard<std::mutex> lock(received_mutex);
    End(remote_tracks_, ended_tracks, id);
    remote_tracks_[id] = track;
]])

replace_code([[
    remote_tracks_.erase(track->id().std_string());
]] [[
    const std::string id = track->id().std_string();
    std::lock_guard<std::mutex> lock(received_mutex);
    End(remote_tracks_, ended_tracks, id);
    TakeOut(remote_streams_, id);
]])

replace_code([[
  remote_streams_[streamId] = scoped_refptr<RTCMediaStream>(stream);
]] [[
  {
    std::lock_guard<std::mutex> lock(received_mutex);
    KeepCopy(remote_streams_, stream);
  }
]])

# In OnTrack. A track can also come to a stream that is known already, or move to another.
replace_code([[
  auto streams = receiver->streams();
]] [[
  auto streams = receiver->streams();
  {
    std::lock_guard<std::mutex> lock(received_mutex);
    if (track.get())
      TakeOut(remote_streams_, track->id().std_string());
    for (const auto& stream : streams.std_vector())
      KeepCopy(remote_streams_, stream);
  }
]])

replace_code([[
  auto it = remote_streams_.find(id);
  if (it != remote_streams_.end())
    return (*it).second;
  return nullptr;
]] [[
  std::vector<scoped_refptr<RTCMediaStream>> ended;
  std::lock_guard<std::mutex> lock(received_mutex);
  ended.swap(ended_streams);
  auto it = remote_streams_.find(id);
  if (it != remote_streams_.end())
    return (*it).second;
  return nullptr;
]])

replace_code([[
  auto known = remote_tracks_.find(id);
  if (known != remote_tracks_.end())
    return (*known).second;

  for (auto it = remote_streams_.begin(); it != remote_streams_.end(); it++) {
    auto remoteStream = (*it).second;
]] [[
  std::vector<scoped_refptr<RTCMediaTrack>> ended;
  std::vector<scoped_refptr<RTCMediaStream>> also_ended;
  std::vector<scoped_refptr<RTCMediaStream>> streams;
  {
    std::lock_guard<std::mutex> lock(received_mutex);
    ended.swap(ended_tracks);
    also_ended.swap(ended_streams);
    auto known = remote_tracks_.find(id);
    if (known != remote_tracks_.end())
      return (*known).second;
    for (const auto& known_stream : remote_streams_)
      streams.push_back(known_stream.second);
  }

  for (const auto& remoteStream : streams) {
]])

replace_code([[
  auto it = remote_streams_.find(id);
  if (it != remote_streams_.end())
    remote_streams_.erase(it);
]] [[
  std::lock_guard<std::mutex> lock(received_mutex);
  End(remote_streams_, ended_streams, id);
]])
# Windows turns other programs down during a call. usual_speaker.h explains it.
if(WIN32)
  replace_code([[
#include "base/refcountedobject.h"
]] [[
#include "base/refcountedobject.h"
#include "usual_speaker.h"
]])
  replace_code([[
  base_->ParseRTCConfiguration(configurationMap, base_->configuration_);
]] [[
  null9::PickUsualSpeaker(base_->audio_device_.get());
  base_->ParseRTCConfiguration(configurationMap, base_->configuration_);
]])
endif()
compile_instead(flutter_peerconnection.cc)

# The freeze. WebRTC's library waits forever if a microphone source is freed while it
# records, because two of its threads then wait for each other. So this never frees one.
# Tracks can share a source, and there is only one for each choice of options.
read_original(flutter_media_stream.cc
  0a4bbd10481db1822a658de8e20f6eccf66945886a950909039c1bb506c96c33)

# The sound of a share. Asking for a microphone with the name "null9-share-sound" gives a
# track that carries only what share_sound/ records. While it is sent, WebRTC keeps the
# microphone's device open, as in any call, but nothing from it gets into this track.
replace_code([[
namespace flutter_webrtc_plugin {
]] [[
#include <atomic>
#include <mutex>

#include "share_sound.h"

namespace flutter_webrtc_plugin {
]])

replace_code([[
void FlutterMediaStream::GetUserAudio(const EncodableMap& constraints,
]] [[
// Never freed, like every source here.
static std::atomic<RTCAudioSource*> share_sound_source{nullptr};

static std::mutex share_sound_mutex;
static auto& recorded_sound = *new std::unique_ptr<share_sound::ShareSound>();

#ifdef _WIN32
#define NULL9_EXPORT extern "C" __declspec(dllexport)
#else
#define NULL9_EXPORT extern "C" __attribute__((visibility("default"), used))
#endif

// lib/call/share_sound.dart calls these two. Starting can take a while, so never do it on
// the app's main thread. With window 0, this records everything but Null9.
NULL9_EXPORT int32_t null9_share_sound_start(uint64_t window) {
  std::lock_guard<std::mutex> lock(share_sound_mutex);
  recorded_sound.reset();
  const share_sound::Take take = [](const int16_t* samples) {
    RTCAudioSource* source = share_sound_source.load();
    if (source != nullptr) {
      source->CaptureFrame(samples, 16, share_sound::kRate,
                           share_sound::kChannels, share_sound::kPiece);
    }
  };
  share_sound::Answer answer;
  if (window == 0) {
    answer = share_sound::StartAll(take, &recorded_sound,
                                   share_sound::OwnProcess());
  } else {
    const uint32_t process = share_sound::ProgramOf(window);
    answer = process == 0
                 ? share_sound::Answer::kUnknownWindow
                 : share_sound::StartProgram(process, take, &recorded_sound);
  }
  return static_cast<int32_t>(answer);
}

NULL9_EXPORT void null9_share_sound_stop() {
  std::lock_guard<std::mutex> lock(share_sound_mutex);
  recorded_sound.reset();
}

void FlutterMediaStream::GetUserAudio(const EncodableMap& constraints,
]])

replace_code([[
    scoped_refptr<RTCAudioSource> source = base_->factory_->CreateAudioSource(
        "audio_input", RTCAudioSource::SourceType::kMicrophone, audio_options);
]] [[
    static auto& sources = *new std::map<int, scoped_refptr<RTCAudioSource>>();
    const bool is_soundboard = sourceId == "null9-soundboard";
    const bool is_share_sound = sourceId == "null9-share-sound";
    const int options = (audio_options.echo_cancellation ? 1 : 0) |
                        (audio_options.auto_gain_control ? 2 : 0) |
                        (audio_options.noise_suppression ? 4 : 0) |
                        (audio_options.highpass_filter ? 8 : 0) |
                        (is_soundboard ? 16 : 0) | (is_share_sound ? 32 : 0);
    scoped_refptr<RTCAudioSource>& source = sources[options];
    if (source.get() == nullptr) {
      source = base_->factory_->CreateAudioSource(
          is_soundboard    ? "null9_soundboard"
          : is_share_sound ? "null9_share_sound"
                           : "audio_input",
          is_soundboard || is_share_sound
              ? RTCAudioSource::SourceType::kCustom
              : RTCAudioSource::SourceType::kMicrophone,
          audio_options);
    }
    if (is_soundboard)
      soundboard = source.get();
    if (is_share_sound)
      share_sound_source = source.get();
]])

# The soundboard. Asking for a microphone with the name "null9-soundboard" gives a track
# that carries only what packages/soundboard hands over here. While it is sent, WebRTC keeps
# the microphone's device open, as in any call, but nothing from it gets into this track.
replace_code([[
void FlutterMediaStream::GetUserAudio(const EncodableMap& constraints,
]] [[
// Never freed, like every source here.
static std::atomic<RTCAudioSource*> soundboard{nullptr};

// Takes 10 ms of one channel at 48 kHz, on any thread.
NULL9_EXPORT void null9_soundboard_capture(const int16_t* sound,
                                           size_t length) {
  RTCAudioSource* source = soundboard.load();
  if (source != nullptr)
    source->CaptureFrame(sound, 16, 48000, 1, length);
}

void FlutterMediaStream::GetUserAudio(const EncodableMap& constraints,
]])
if(WIN32)
  replace_code([[
#include "share_sound.h"
]] [[
#include "share_sound.h"
#include "usual_speaker.h"
]])
  replace_code([[
    if (device_id != "" && device_id == cur_device_id) {
      base_->audio_device_->SetPlayoutDevice(i);
]] [[
    if (device_id != "" && device_id == cur_device_id) {
      null9::has_chosen_speaker = true;
      null9::SetCurrentSpeaker(device_id);
      base_->audio_device_->SetPlayoutDevice(i);
]])
endif()
compile_instead(flutter_media_stream.cc)
add_subdirectory("${CMAKE_CURRENT_LIST_DIR}/share_sound" share_sound)
target_link_libraries(flutter_webrtc_plugin PRIVATE share_sound)

# Recording. The app asks WebRTC to hand the sound of a track to packages/call_recorder. The
# sound of a microphone comes here before the switch that mute and push to talk use, and
# that of others also while they are not heard. So this looks at the same switch, and
# passes on nothing while a track is off.
#
# The second sound device takes the sound of a track in the same way. second_device/README.md
# explains it.
read_original(flutter_webrtc.cc
  50f85e53dc03cf94060c973f1919990fb4ffa12f98ee7daea1d1e2b1ef28ead8)

replace_code([[
static EventChannelProxy* eventChannelProxy = nullptr;
]] [[
static EventChannelProxy* eventChannelProxy = nullptr;

namespace {

// recorder_take in packages/call_recorder.
using TakeSound = void (*)(uint64_t source,
                           const void* sound,
                           int rate,
                           size_t channels,
                           size_t frames);

class RecordedTrack : public AudioTrackSink {
 public:
  RecordedTrack(TakeSound take, uint64_t source, bool is_on)
      : take_(take), source_(source), is_on_(is_on) {}

  // Runs on WebRTC's threads.
  void OnData(const void* audio_data,
              int bits_per_sample,
              int sample_rate,
              size_t number_of_channels,
              size_t number_of_frames) override {
    if (is_on_ && bits_per_sample == 16)
      take_(source_, audio_data, sample_rate, number_of_channels,
            number_of_frames);
  }

  const TakeSound take_;
  const uint64_t source_;

  // Asking the track itself would wait for another thread.
  std::atomic<bool> is_on_;
};

// Placing people. placed_voice.h changes a voice in the media library's own memory, before
// its volume and the mix. The library does not promise that this works, so
// integration_test/placed_voice_test.dart checks it.
class PlacedTrack : public AudioTrackSink {
 public:
  // Runs on WebRTC's threads.
  void OnData(const void* audio_data,
              int bits_per_sample,
              int sample_rate,
              size_t number_of_channels,
              size_t number_of_frames) override {
    channels_ = static_cast<int>(number_of_channels);
    if (bits_per_sample == 16 && number_of_channels == 2)
      voice_.Change(static_cast<int16_t*>(const_cast<void*>(audio_data)),
                    number_of_frames, sample_rate);
  }

  null9::PlacedVoice voice_;

  // 0 until something was played.
  std::atomic<int> channels_{0};
};

struct Placed {
  scoped_refptr<RTCMediaTrack> track;
  PlacedTrack* sink;
};

// By track id. Only the main thread uses this.
auto& placed_tracks = *new std::map<std::string, Placed>();

// Each of a track's sinks hears what those before it left. A recording has its own volume
// for each voice, but no sides, so it has to come first.
void PlaceLast(const std::string& track_id) {
  auto it = placed_tracks.find(track_id);
  if (it == placed_tracks.end())
    return;
  auto* track = static_cast<RTCAudioTrack*>(it->second.track.get());
  track->RemoveSink(it->second.sink);
  track->AddSink(it->second.sink);
}

void ForgetPlace(const std::string& track_id) {
  auto it = placed_tracks.find(track_id);
  if (it == placed_tracks.end())
    return;
  // Never freed, as below.
  static_cast<RTCAudioTrack*>(it->second.track.get())
      ->RemoveSink(it->second.sink);
  placed_tracks.erase(it);
}

struct Recorded {
  scoped_refptr<RTCMediaTrack> track;
  RecordedTrack* sink;
};

// By track id. Only the main thread uses this.
auto& recorded_tracks = *new std::map<std::string, Recorded>();

void SwitchRecorded(const std::string& track_id, bool is_on) {
  auto it = recorded_tracks.find(track_id);
  if (it != recorded_tracks.end())
    it->second.sink->is_on_ = is_on;
}

void StopRecording(const std::string& track_id) {
  auto it = recorded_tracks.find(track_id);
  if (it == recorded_tracks.end())
    return;
  // Never freed, because WebRTC could still be using it. It is tiny.
  it->second.sink->is_on_ = false;
  static_cast<RTCAudioTrack*>(it->second.track.get())
      ->RemoveSink(it->second.sink);
  recorded_tracks.erase(it);
}

// Never freed, like the threads that use it.
auto& other_speaker = *new second_device::SecondDevice();

// What a track that plays on the second device sounds like. The volume of the track itself
// is 0 meanwhile.
class MovedTrack : public AudioTrackSink {
 public:
  MovedTrack(scoped_refptr<RTCAudioProcessing> echo_removal,
             uint64_t source,
             float volume,
             bool is_on)
      : sound_(volume), echo_removal_(echo_removal), source_(source) {
    sound_.SwitchOn(is_on);
  }

  // Runs on the thread that plays, just before WebRTC mixes the tracks.
  void OnData(const void* audio_data,
              int bits_per_sample,
              int sample_rate,
              size_t number_of_channels,
              size_t number_of_frames) override {
    int16_t piece[second_device::kPiece * 2];
    if (!sound_.Take(audio_data, bits_per_sample, sample_rate,
                     number_of_channels, number_of_frames, piece))
      return;
    other_speaker.Add(source_, piece);
#ifdef NULL9_HAS_SECOND_DEVICE
    echo_removal_->AddSoundOfOtherDevice(piece);
#endif
  }

  second_device::TrackSound sound_;

 private:
  const scoped_refptr<RTCAudioProcessing> echo_removal_;
  const uint64_t source_;
};

struct Moved {
  scoped_refptr<RTCMediaTrack> track;
  MovedTrack* sink;
};

// By track id. Only the main thread uses this.
auto& moved_tracks = *new std::map<std::string, Moved>();

void SwitchMoved(const std::string& track_id, bool is_on) {
  auto it = moved_tracks.find(track_id);
  if (it != moved_tracks.end())
    it->second.sink->sound_.SwitchOn(is_on);
}

void MoveBack(const std::string& track_id) {
  auto it = moved_tracks.find(track_id);
  if (it == moved_tracks.end())
    return;
  // Never freed, for the same reason as a recorded one.
  it->second.sink->sound_.SwitchOn(false);
  static_cast<RTCAudioTrack*>(it->second.track.get())
      ->RemoveSink(it->second.sink);
  moved_tracks.erase(it);
}

}  // namespace

// lib/call/placed_tracks.dart calls this. It can take a while, so never on the app's main
// thread. 0 if nobody knows.
#ifdef _WIN32
extern "C" __declspec(dllexport)
#else
extern "C" __attribute__((visibility("default"), used))
#endif
int32_t null9_speaker_channels() {
  return null9::SpeakerChannels();
}
]])

replace_code([[
namespace flutter_webrtc_plugin {
]] [[
#include <atomic>

#include "placed_voice.h"
#include "second_device.h"
#include "speaker_channels.h"
#include "track_sound.h"

namespace flutter_webrtc_plugin {
]])

replace_code([[
  if (method_call.method_name().compare("createPeerConnection") == 0) {
]] [[
  if (method_call.method_name().compare("null9RecordTrack") == 0) {
    const EncodableMap params =
        GetValue<EncodableMap>(*method_call.arguments());
    const std::string track_id = findString(params, "trackId");
    StopRecording(track_id);
    scoped_refptr<RTCMediaTrack> track = MediaTrackForId(track_id);
    if (track.get() == nullptr || track->kind().std_string() != "audio") {
      result->Error("No such track");
      return;
    }
    auto sink = new RecordedTrack(
        reinterpret_cast<TakeSound>(
            static_cast<intptr_t>(findLongInt(params, "take"))),
        static_cast<uint64_t>(findLongInt(params, "source")), track->enabled());
    recorded_tracks[track_id] = {track, sink};
    static_cast<RTCAudioTrack*>(track.get())->AddSink(sink);
    PlaceLast(track_id);
    result->Success();
  } else if (method_call.method_name().compare("null9PlaceTrack") == 0) {
    const EncodableMap params =
        GetValue<EncodableMap>(*method_call.arguments());
    const std::string track_id = findString(params, "trackId");
    scoped_refptr<RTCMediaTrack> track = MediaTrackForId(track_id);
    if (track.get() == nullptr || track->kind().std_string() != "audio") {
      ForgetPlace(track_id);
      result->Error("No such track");
      return;
    }
    // A new track can have the name of one that is gone.
    auto known = placed_tracks.find(track_id);
    if (known != placed_tracks.end() &&
        known->second.track.get() != track.get())
      ForgetPlace(track_id);
    Placed& placed = placed_tracks[track_id];
    const bool is_new = placed.sink == nullptr;
    if (is_new)
      placed = {track, new PlacedTrack()};
    const EncodableValue degrees = findEncodableValue(params, "degrees");
    if (TypeIs<double>(degrees))
      placed.sink->voice_.Place(static_cast<float>(GetValue<double>(degrees)));
    else
      placed.sink->voice_.Stop();
    if (is_new)
      static_cast<RTCAudioTrack*>(track.get())->AddSink(placed.sink);
    result->Success(EncodableValue(placed.sink->channels_.load()));
  } else if (method_call.method_name().compare("null9ForgetPlace") == 0) {
    const EncodableMap params =
        GetValue<EncodableMap>(*method_call.arguments());
    ForgetPlace(findString(params, "trackId"));
    result->Success();
  } else if (method_call.method_name().compare("null9StopRecordingTrack") ==
             0) {
    const EncodableMap params =
        GetValue<EncodableMap>(*method_call.arguments());
    StopRecording(findString(params, "trackId"));
    result->Success();
  } else if (method_call.method_name().compare("null9UseSecondDevice") == 0) {
    const EncodableMap params =
        GetValue<EncodableMap>(*method_call.arguments());
    const std::string id = findString(params, "deviceId");
#ifndef NULL9_HAS_SECOND_DEVICE
    if (!id.empty()) {
      result->Error("This WebRTC can't keep a second device out of the microphone");
      return;
    }
#endif
    other_speaker.Use(id);
    result->Success();
  } else if (method_call.method_name().compare("null9SecondDevice") == 0) {
    const second_device::State state = other_speaker.state();
    EncodableMap answer;
    answer[EncodableValue("status")] =
        EncodableValue(static_cast<int32_t>(state.status));
    answer[EncodableValue("lateMs")] = EncodableValue(state.late_ms);
    result->Success(EncodableValue(answer));
  } else if (method_call.method_name().compare("null9MoveTrack") == 0) {
    const EncodableMap params =
        GetValue<EncodableMap>(*method_call.arguments());
    const std::string track_id = findString(params, "trackId");
    const float volume = static_cast<float>(findDouble(params, "volume"));
    scoped_refptr<RTCMediaTrack> track = MediaTrackForId(track_id);
    if (track.get() == nullptr || track->kind().std_string() != "audio") {
      MoveBack(track_id);
      result->Error("No such track");
      return;
    }
    auto moved = moved_tracks.find(track_id);
    if (moved != moved_tracks.end() && moved->second.track == track) {
      moved->second.sink->sound_.SetVolume(volume);
    } else {
      MoveBack(track_id);
      static uint64_t last_source = 0;
      auto sink = new MovedTrack(audio_processing(), ++last_source, volume,
                                 track->enabled());
      moved_tracks[track_id] = {track, sink};
      static_cast<RTCAudioTrack*>(track.get())->AddSink(sink);
    }
    result->Success();
  } else if (method_call.method_name().compare("null9MoveTrackBack") == 0) {
    const EncodableMap params =
        GetValue<EncodableMap>(*method_call.arguments());
    MoveBack(findString(params, "trackId"));
    result->Success();
  } else if (method_call.method_name().compare("createPeerConnection") == 0) {
]])

replace_code([[
      track->set_enabled(GetValue<bool>(enable));
]] [[
      const bool is_on = GetValue<bool>(enable);
      if (!is_on) {
        SwitchRecorded(track_id, false);
        SwitchMoved(track_id, false);
      }
      track->set_enabled(is_on);
      SwitchRecorded(track_id, is_on);
      SwitchMoved(track_id, is_on);
]])

# The last seconds of a stream. stream_buffer/README.md says what for. Only our own build of
# WebRTC hands over what it needs, and the app looks whether it is there.
if(EXISTS "$ENV{FLUTTER_WEBRTC_LIBWEBRTC_DIR}/include/rtc_encoded_video.h")
  replace_code([[
#include "second_device.h"
]] [[
#include "connect.h"
#include "second_device.h"
]])
  replace_code([[
  } else if (method_call.method_name().compare("createPeerConnection") == 0) {
]] [[
  } else if (method_call.method_name().compare("null9KeepTrack") == 0) {
    const EncodableMap params =
        GetValue<EncodableMap>(*method_call.arguments());
    if (null9::KeepTrack(findLongInt(params, "id"),
                         MediaTrackForId(findString(params, "trackId")))) {
      result->Success();
    } else {
      result->Error("Can't keep this track");
    }
  } else if (method_call.method_name().compare("null9LookAfterKept") == 0) {
    const EncodableMap params =
        GetValue<EncodableMap>(*method_call.arguments());
    null9::LookAfterKept(findLongInt(params, "id"));
    result->Success();
  } else if (method_call.method_name().compare("null9ForgetKept") == 0) {
    const EncodableMap params =
        GetValue<EncodableMap>(*method_call.arguments());
    null9::ForgetKept(findLongInt(params, "id"));
    result->Success();
  } else if (method_call.method_name().compare("createPeerConnection") == 0) {
]])
  add_subdirectory("${CMAKE_CURRENT_LIST_DIR}/stream_buffer" stream_buffer)
  target_sources(flutter_webrtc_plugin PRIVATE
    "${CMAKE_CURRENT_LIST_DIR}/stream_buffer/connect.cc")
  target_link_libraries(flutter_webrtc_plugin PRIVATE stream_buffer)
endif()

# Changing networks in a call. Sends over the network that the computer uses now, and gives up a
# dead way sooner. webrtc/networks.patch adds it to our own build of WebRTC.
set(connection_header "$ENV{FLUTTER_WEBRTC_LIBWEBRTC_DIR}/include/rtc_peerconnection.h")
if(EXISTS "${connection_header}")
  file(STRINGS "${connection_header}" can_prefer REGEX "PreferNetwork")
  if(can_prefer)
    replace_code([[
  } else if (method_call.method_name().compare("createPeerConnection") == 0) {
]] [[
  } else if (method_call.method_name().compare("null9PreferNetwork") == 0) {
    const EncodableMap params =
        GetValue<EncodableMap>(*method_call.arguments());
    const std::string kind = findString(params, "kind");
    const libwebrtc::RTCNetworkKind preferred =
        kind == "ethernet" ? libwebrtc::kEthernetNetwork
        : kind == "wifi"   ? libwebrtc::kWifiNetwork
        : kind == "mobile" ? libwebrtc::kCellularNetwork
                           : libwebrtc::kAnyNetwork;
    const int give_up_after = static_cast<int>(findLongInt(params, "giveUpAfter"));
    const int check_every = static_cast<int>(findLongInt(params, "checkEvery"));
    for (const auto& connection : peerconnections_)
      connection.second->PreferNetwork(preferred, give_up_after, check_every);
    result->Success();
  } else if (method_call.method_name().compare("createPeerConnection") == 0) {
]])
  endif()
endif()

compile_instead(flutter_webrtc.cc)
add_subdirectory("${CMAKE_CURRENT_LIST_DIR}/second_device" second_device)
target_link_libraries(flutter_webrtc_plugin PRIVATE second_device)
# Only our own build of WebRTC can take what the second device plays out of the microphone. With
# flutter_webrtc's own, as in some tests, nothing plays there.
if(NOT "$ENV{FLUTTER_WEBRTC_LIBWEBRTC_DIR}" STREQUAL "")
  target_compile_definitions(flutter_webrtc_plugin PRIVATE NULL9_HAS_SECOND_DEVICE)
endif()

# How long to wait for lost voice that is sent again. For each percent of the packets that
# waiting saves, WebRTC delays the sound by up to this many milliseconds. Its own choice is
# 20, which leaves gaps when several packets in a row are lost. It only waits while packets
# come late or in the wrong order, so a good network stays as fast. flutter_webrtc has no
# option for this. docs/voice-settings.md has the measurements.
set(MS_PER_LOST_PERCENT 60)
read_original(flutter_webrtc_base.cc
  2678d55640628316165e704a1ae8e954ea3ab31ed4c1c2ca1bdb4b127f66b6a9)

replace_code([[
  if (field_trials.empty()) {
]] [[
  field_trials.push_back(FieldTrial("WebRTC-Audio-NetEqDelayManagerConfig",
                                    "ms_per_loss_percent:@MS_PER_LOST_PERCENT@"));
  if (field_trials.empty()) {
]])

# Windows' own echo removal would record at 16 kHz. own_echo_removal.h explains it.
if(WIN32)
  replace_code([[
#include "rtc_field_trials.h"
]] [[
#include "rtc_field_trials.h"

#include "own_echo_removal.h"
]])
  replace_code([[
  factory_ = LibWebRTC::CreateRTCPeerConnectionFactory();
  factory_->Initialize();
]] [[
  {
    null9::OwnEchoRemoval own_echo_removal;
    factory_ = LibWebRTC::CreateRTCPeerConnectionFactory();
    factory_->Initialize();
  }
]])
endif()
target_include_directories(flutter_webrtc_plugin PRIVATE "${CMAKE_CURRENT_LIST_DIR}")
compile_instead(flutter_webrtc_base.cc)

# Shares of HDR screens. hdr_share/README.md says what was wrong. For every picture of a
# share, this asks hdr_share for a better one. Without an HDR screen it has none, and the
# share stays as flutter_webrtc made it.
if(WIN32)
  add_subdirectory("${CMAKE_CURRENT_LIST_DIR}/hdr_share" hdr_share)
  target_link_libraries(flutter_webrtc_plugin PRIVATE hdr_share)

  # Only for integration_test/hdr_share_test.dart. Never set it for a build that people use.
  set(HDR_TEST_PEAK 0)
  if(DEFINED ENV{NULL9_TEST_HDR_PEAK})
    set(HDR_TEST_PEAK "$ENV{NULL9_TEST_HDR_PEAK}")
  endif()

  read_original(flutter_screen_capture.cc
    5fd92ad57ea1b0464b8adcc2585b7b5fa044140bac4b905217b425c023b015d2)

  replace_code([[
class FlutterScreenCapture::ObserverProxy : public MediaListObserver,
]] [[
class HdrPictures : public RTCVideoProcessor {
 public:
  explicit HdrPictures(std::unique_ptr<hdr_share::HdrShare> share)
      : share_(std::move(share)) {}

  scoped_refptr<RTCVideoFrame> Process(
      scoped_refptr<RTCVideoFrame> ordinary) override {
    std::lock_guard<std::mutex> lock(mutex_);
    // WebRTC sends a single black pixel for a window that can't be seen.
    if (!share_ || (ordinary->width() <= 1 && ordinary->height() <= 1))
      return ordinary;
    switch (share_->Next([this](const hdr_share::Planes& planes) {
      newest_ = RTCVideoFrame::Create(
          planes.width, planes.height, planes.y, planes.y_stride, planes.u,
          planes.u_stride, planes.v, planes.v_stride);
    })) {
      case hdr_share::Answer::kUseOrdinary:
        newest_ = nullptr;
        return ordinary;
      case hdr_share::Answer::kWait:
        // Better nothing for a moment than a flash of wrong colors.
        return nullptr;
      case hdr_share::Answer::kSame:
      case hdr_share::Answer::kNew:
        break;
    }
    return newest_;
  }

  void Stop() {
    std::lock_guard<std::mutex> lock(mutex_);
    share_.reset();
    newest_ = nullptr;
  }

 private:
  std::mutex mutex_;
  std::unique_ptr<hdr_share::HdrShare> share_;
  scoped_refptr<RTCVideoFrame> newest_;
};

std::mutex hdr_mutex;

// The shares that are running now.
auto& hdr_pictures = *new std::map<RTCDesktopCapturer*, HdrPictures*>();

void AddHdrPictures(scoped_refptr<RTCDesktopCapturer> capturer,
                    scoped_refptr<RTCVideoSource> video_source,
                    scoped_refptr<MediaSource> source,
                    bool with_cursor) {
  long long id = 0;
  try {
    id = std::stoll(source->id().std_string());
  } catch (...) {
    return;
  }
  hdr_share::Options options;
  options.with_cursor = with_cursor;
  options.test_peak = static_cast<float>(@HDR_TEST_PEAK@);
  // Never freed, because WebRTC may still be using it when the share ends. Stop() lets
  // go of everything that takes space.
  auto* pictures = new HdrPictures(
      source->type() == kWindow
          ? hdr_share::ForWindow(static_cast<intptr_t>(id), options)
          : hdr_share::ForScreen(static_cast<int>(id), options));
  {
    std::lock_guard<std::mutex> lock(hdr_mutex);
    hdr_pictures[capturer.get()] = pictures;
  }
  video_source->AddProcessor(pictures);
}

void StopHdrPictures(RTCDesktopCapturer* capturer) {
  HdrPictures* pictures = nullptr;
  {
    std::lock_guard<std::mutex> lock(hdr_mutex);
    auto it = hdr_pictures.find(capturer);
    if (it == hdr_pictures.end())
      return;
    pictures = it->second;
    hdr_pictures.erase(it);
  }
  pictures->Stop();
}

class FlutterScreenCapture::ObserverProxy : public MediaListObserver,
]])

  replace_code([[
#include <chrono>
#include <stdexcept>
]] [[
#include <chrono>
#include <map>
#include <stdexcept>

#include "hdr_share.h"
#include "rtc_video_processor.h"
]])

  # In the observer, because it also hears of shares that end while the app closes.
  replace_code([[
  void OnStop(scoped_refptr<RTCDesktopCapturer> capturer) override {
    std::lock_guard<std::mutex> lock(mutex_);
]] [[
  void OnStop(scoped_refptr<RTCDesktopCapturer> capturer) override {
    StopHdrPictures(capturer.get());
    std::lock_guard<std::mutex> lock(mutex_);
]])

  replace_code([[
  // TODO: RTCVideoSource -> RTCVideoTrack

]] [[
  AddHdrPictures(desktop_capturer, video_source, source, show_cursor);

]])
  compile_instead(flutter_screen_capture.cc)
endif()

# Decoding streams on the graphics card. hw_watch/README.md says how. Only our own build of
# WebRTC has a place for it, and the app offers it only if it is there.
if(WIN32 AND EXISTS "$ENV{FLUTTER_WEBRTC_LIBWEBRTC_DIR}/include/rtc_video_decoder.h")
  add_subdirectory("${CMAKE_CURRENT_LIST_DIR}/hw_watch" hw_watch)
  target_sources(flutter_webrtc_plugin PRIVATE "${CMAKE_CURRENT_LIST_DIR}/hw_watch/connect.cc")
  target_link_libraries(flutter_webrtc_plugin PRIVATE hw_watch)
  # Only for integration_test/card_decoding_test.dart. Never set it for a build that people use.
  if(DEFINED ENV{NULL9_TEST_DECODE_ON_PROCESSOR})
    target_compile_definitions(flutter_webrtc_plugin PRIVATE NULL9_DECODE_TEST)
    target_compile_definitions(hw_watch_program PRIVATE NULL9_DECODE_TEST)
  endif()
endif()

# Another crash. Flutter draws on a thread of its own, which may still be reading a picture when
# the app lets go of it. On Windows, flutter_webrtc waits for that thread. On Linux it freed
# the picture at once, and the thread then wrote over whatever came to that place, or read
# from it. So leaving a stream could end the app.
read_original(flutter_video_renderer.cc
  c4edbd4ec7c692ceb4f5a0b02f2dc2fe253d8a3a3a91fa79a3d8184026712ab6)
# Also when a picture goes on with another track. Its size is set with the next picture.
replace_code([[
    pixel_buffer_.reset(new FlutterDesktopPixelBuffer());
    pixel_buffer_->width = 0;
    pixel_buffer_->height = 0;
    first_frame_rendered = true;
]] [[
    {
      std::lock_guard<std::mutex> lock(mutex_);
      if (!pixel_buffer_)
        pixel_buffer_ = std::make_unique<FlutterDesktopPixelBuffer>();
    }
    first_frame_rendered = true;
]])
if(NOT WIN32)
  # Flutter for Linux doesn't say when its thread is done. No picture takes it this long.
  replace_code([[
    base_->textures_->UnregisterTexture(texture_id);
#endif
]] [[
    // The id is the address of what Flutter reads the picture through.
    struct Ended {
      scoped_refptr<FlutterVideoRenderer> renderer;
      GObject* texture;
    };
    auto* ended = new Ended{
        renderer, G_OBJECT(g_object_ref(reinterpret_cast<gpointer>(texture_id)))};
    base_->textures_->UnregisterTexture(texture_id);
    g_timeout_add_seconds(
        10,
        [](gpointer data) -> gboolean {
          auto* ended = static_cast<Ended*>(data);
          g_object_unref(ended->texture);
          delete ended;
          return G_SOURCE_REMOVE;
        },
        ended);
#endif
]])
  compile_instead(flutter_video_renderer.cc)
endif()

# Showing video. hw_show/README.md says how. flutter_webrtc turns every picture into RGB on the
# processor, which the graphics card does here instead. Where it can't, all stays as it was.
if(WIN32)
  add_subdirectory("${CMAKE_CURRENT_LIST_DIR}/hw_show" hw_show)
  target_link_libraries(flutter_webrtc_plugin PRIVATE hw_show)

  # Only for integration_test/video_colors_test.dart. Never set it for a build that people use.
  set(SHOW_ON_PROCESSOR false)
  if(DEFINED ENV{NULL9_TEST_SHOW_ON_PROCESSOR})
    set(SHOW_ON_PROCESSOR true)
  endif()

  replace_code([[
#include "flutter_video_renderer.h"

namespace flutter_webrtc_plugin {
]] [[
#include "flutter_video_renderer.h"

#include "card_video_renderer.h"
#include "card_failure.h"

namespace flutter_webrtc_plugin {

namespace {

Microsoft::WRL::ComPtr<IDXGIAdapter> adapter_to_open;

// Null if this computer can't show video this way.
std::shared_ptr<hw_show::Card>& OpenCard() {
  static auto& card = *new std::shared_ptr<hw_show::Card>(
      hw_show::Card::Open(adapter_to_open.Get(), @SHOW_ON_PROCESSOR@));
  return card;
}

}  // namespace

void ShowOnCard(IDXGIAdapter* adapter) {
  adapter_to_open = adapter;
}

// For the test.
extern "C" __declspec(dllexport) int null9_shows_on_card() {
  return OpenCard() != nullptr;
}

// For the app's log: how many pictures the card refused, and what the last one was.
extern "C" __declspec(dllexport) int32_t null9_show_failures(int32_t* step, int32_t* code) {
  const auto reported = hw_show::Reported();
  *step = static_cast<int32_t>(reported.last.step);
  *code = static_cast<int32_t>(reported.last.code);
  return reported.count;
}
]])
  replace_code([[
    std::unique_ptr<MethodResultProxy> result) {
  auto texture = new RefCountedObject<FlutterVideoRenderer>();
  auto textureVariant =
      std::make_unique<flutter::TextureVariant>(flutter::PixelBufferTexture(
          [texture](size_t width,
                    size_t height) -> const FlutterDesktopPixelBuffer* {
            return texture->CopyPixelBuffer(width, height);
          }));
]] [[
    std::unique_ptr<MethodResultProxy> result) {
  FlutterVideoRenderer* texture = nullptr;
  std::unique_ptr<flutter::TextureVariant> textureVariant;
  if (const auto card = OpenCard()) {
    auto* on_card = new RefCountedObject<CardVideoRenderer>(card);
    texture = on_card;
    textureVariant =
        std::make_unique<flutter::TextureVariant>(flutter::GpuSurfaceTexture(
            kFlutterDesktopGpuSurfaceTypeDxgiSharedHandle,
            [on_card](size_t, size_t) { return on_card->Obtain(); }));
  } else {
    texture = new RefCountedObject<FlutterVideoRenderer>();
    textureVariant =
        std::make_unique<flutter::TextureVariant>(flutter::PixelBufferTexture(
            [texture](size_t width,
                      size_t height) -> const FlutterDesktopPixelBuffer* {
              return texture->CopyPixelBuffer(width, height);
            }));
  }
]])
  compile_instead(flutter_video_renderer.cc)

  # Only here does flutter_webrtc know which card Flutter draws with.
  read_original(flutter_webrtc_plugin.cc
    842362b6e85df09d99d3743ed7dbcb0527eb01ca7c449aed39ae9a6ae782bf14 "")
  replace_code([[
#include "task_runner_windows.h"
]] [[
#include "card_video_renderer.h"
#include "task_runner_windows.h"
]])
  replace_code([[
  flutter_webrtc_plugin::FlutterWebRTCPluginImpl::RegisterWithRegistrar(
]] [[
  Microsoft::WRL::ComPtr<IDXGIAdapter> adapter;
  if (FlutterDesktopPluginRegistrarGetGraphicsAdapter(registrar, &adapter))
    flutter_webrtc_plugin::ShowOnCard(adapter.Get());
  flutter_webrtc_plugin::FlutterWebRTCPluginImpl::RegisterWithRegistrar(
]])
  compile_instead(flutter_webrtc_plugin.cc "")
endif()
