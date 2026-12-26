# Fixes a crash and a freeze in flutter_webrtc 1.8.0.
#
# This compiles corrected copies of two files, and leaves the package as it is. With any
# other version of those files, the build stops here. Then check whether flutter_webrtc
# has fixed this itself. If it has, remove this file and the lines that include it.

get_target_property(webrtc_folder flutter_webrtc_plugin SOURCE_DIR)

function(read_original name expected_hash)
  file(READ "${webrtc_folder}/../common/cpp/src/${name}" code)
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
  set(original "../common/cpp/src/${name}")
  set(fixed "${CMAKE_CURRENT_BINARY_DIR}/fixed_${name}")
  file(CONFIGURE OUTPUT "${fixed}" CONTENT "${code}" @ONLY)
  get_target_property(sources flutter_webrtc_plugin SOURCES)
  if(NOT original IN_LIST sources)
    message(FATAL_ERROR "flutter_webrtc no longer compiles ${original}")
  endif()
  list(REMOVE_ITEM sources "${original}")
  set_target_properties(flutter_webrtc_plugin PROPERTIES SOURCES "${sources};${fixed}")
endfunction()

# The crash, as issue 183 describes. WebRTC's own thread adds and removes received tracks
# while the app's main thread looks them up, without a lock. The app then crashes if it
# uses a track that is just going away.
read_original(flutter_peerconnection.cc
  65dd7c9d12559ebe3d09e9c46dd3cfb1136b0d4747b1d0d1dd3fc5fe2f573c42)

replace_code([[
namespace flutter_webrtc_plugin {
]] [[
namespace flutter_webrtc_plugin {

namespace {

// Guards every remote_tracks_ and ended_tracks. Never let go of a track while holding
// it: that can wait for WebRTC's thread, which may be waiting for this lock.
std::mutex tracks_mutex;

// Tracks that were removed or replaced. The main thread may still be using one, so it
// lets go of them itself, at its next lookup. Never freed, because WebRTC may be gone
// by the time the app exits.
auto& ended_tracks = *new std::vector<scoped_refptr<RTCMediaTrack>>();

void EndTrack(std::map<std::string, scoped_refptr<RTCMediaTrack>>& tracks,
              const std::string& id) {
  auto it = tracks.find(id);
  if (it == tracks.end())
    return;
  ended_tracks.push_back(it->second);
  tracks.erase(it);
}

}  // namespace
]])

# In both OnAddTrack and OnTrack.
replace_code([[
    remote_tracks_[track->id().std_string()] = track;
]] [[
    const std::string id = track->id().std_string();
    std::lock_guard<std::mutex> lock(tracks_mutex);
    EndTrack(remote_tracks_, id);
    remote_tracks_[id] = track;
]])

replace_code([[
    remote_tracks_.erase(track->id().std_string());
]] [[
    const std::string id = track->id().std_string();
    std::lock_guard<std::mutex> lock(tracks_mutex);
    EndTrack(remote_tracks_, id);
]])

replace_code([[
  auto known = remote_tracks_.find(id);
  if (known != remote_tracks_.end())
    return (*known).second;
]] [[
  std::vector<scoped_refptr<RTCMediaTrack>> ended;
  {
    std::lock_guard<std::mutex> lock(tracks_mutex);
    ended.swap(ended_tracks);
    auto known = remote_tracks_.find(id);
    if (known != remote_tracks_.end())
      return (*known).second;
  }
]])

compile_instead(flutter_peerconnection.cc)

# The freeze. WebRTC's library waits forever if a microphone source is freed while it
# records, because two of its threads then wait for each other. So this never frees one.
# Tracks can share a source, and there is only one for each choice of options.
read_original(flutter_media_stream.cc
  0a4bbd10481db1822a658de8e20f6eccf66945886a950909039c1bb506c96c33)

replace_code([[
    scoped_refptr<RTCAudioSource> source = base_->factory_->CreateAudioSource(
        "audio_input", RTCAudioSource::SourceType::kMicrophone, audio_options);
]] [[
    static auto& sources = *new std::map<int, scoped_refptr<RTCAudioSource>>();
    const int options = (audio_options.echo_cancellation ? 1 : 0) |
                        (audio_options.auto_gain_control ? 2 : 0) |
                        (audio_options.noise_suppression ? 4 : 0) |
                        (audio_options.highpass_filter ? 8 : 0);
    scoped_refptr<RTCAudioSource>& source = sources[options];
    if (source.get() == nullptr) {
      source = base_->factory_->CreateAudioSource(
          "audio_input", RTCAudioSource::SourceType::kMicrophone,
          audio_options);
    }
]])
compile_instead(flutter_media_stream.cc)
