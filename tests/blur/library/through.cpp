// Sends a made-up camera through our media library, in a call between two ends in this program,
// and looks for clear pictures: in the preview of the one who sends, and at the other end.
//
//   through <case>
//
// The room is a checkered wall, which a blur wipes out. So a picture with checks is a clear one.
// Plain stripes from side to side would not do: the model takes them for a person.
#ifdef _WIN32
#include <winsock2.h>
#endif

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <future>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#include "guard.h"
#include "libwebrtc.h"
#include "rtc_peerconnection.h"
#include "rtc_peerconnection_factory.h"

namespace rtc = libwebrtc;
using std::chrono::milliseconds;
using std::this_thread::sleep_for;
template <typename T>
using Ref = rtc::scoped_refptr<T>;

extern "C" {
const void* blur_new(int32_t breaks, uint32_t after);
int32_t blur_picture(const void* behind, const camera_background::Part* parts, int32_t width,
                     int32_t height, uint8_t* out, size_t length);
void blur_choose(const void* behind, uint32_t choice);
int32_t blur_state(const void* behind);
}

namespace {

constexpr int kWidth = 1280;
constexpr int kHeight = 720;
constexpr int kPairs = 40;

// Counts the pictures that arrive somewhere, and the clear ones.
class Watcher : public rtc::RTCVideoRenderer<Ref<rtc::RTCVideoFrame>> {
 public:
  void OnFrame(Ref<rtc::RTCVideoFrame> frame) override {
    // One field to the right, a clear picture is the opposite.
    const int step = frame->width() / (2 * kPairs);
    int shows = 0, count = 0;
    for (int y = 0; y < frame->height(); y += 4) {
      const uint8_t* line = frame->DataY() + y * frame->StrideY();
      for (int x = 0; x + step < frame->width(); x += 2, count++)
        shows += std::abs(line[x] - line[x + step]) > 40;
    }
    all++;
    // A clear one shows checks nearly everywhere, apart from their edges.
    if (shows * 2 > count) clear++;
    most = std::max(most.load(), shows * 100 / count);
  }
  std::atomic<int> all{0}, clear{0};
  // The largest part of a picture that showed checks, in percent.
  std::atomic<int> most{0};
};

class End : public rtc::RTCPeerConnectionObserver {
 public:
  using Candidate = Ref<rtc::RTCIceCandidate>;
  End(rtc::RTCPeerConnectionFactory* factory, Watcher* watcher) : watcher_(watcher) {
    connection = factory->Create(rtc::RTCConfiguration(), rtc::RTCMediaConstraints::Create());
    connection->RegisterRTCPeerConnectionObserver(this);
  }

  void OnIceCandidate(Candidate candidate) override {
    std::lock_guard<std::mutex> lock(mutex_);
    candidates_.push_back(candidate);
  }
  void OnTrack(Ref<rtc::RTCRtpTransceiver> transceiver) override {
    if (!watcher_) return;
    track_ = static_cast<rtc::RTCVideoTrack*>(transceiver->receiver()->track().get());
    track_->AddRenderer(watcher_);
  }
  std::vector<Candidate> TakeCandidates() {
    std::lock_guard<std::mutex> lock(mutex_);
    return std::move(candidates_);
  }
  void Close() {
    if (track_) track_->RemoveRenderer(watcher_);
    connection->Close();
  }

  void OnSignalingState(rtc::RTCSignalingState) override {}
  void OnPeerConnectionState(rtc::RTCPeerConnectionState) override {}
  void OnIceGatheringState(rtc::RTCIceGatheringState) override {}
  void OnIceConnectionState(rtc::RTCIceConnectionState) override {}
  void OnAddStream(Ref<rtc::RTCMediaStream>) override {}
  void OnRemoveStream(Ref<rtc::RTCMediaStream>) override {}
  void OnDataChannel(Ref<rtc::RTCDataChannel>) override {}
  void OnRenegotiationNeeded() override {}
  void OnAddTrack(rtc::vector<Ref<rtc::RTCMediaStream>>, Ref<rtc::RTCRtpReceiver>) override {}
  void OnRemoveTrack(Ref<rtc::RTCRtpReceiver>) override {}

  Ref<rtc::RTCPeerConnection> connection;

 private:
  Watcher* watcher_;
  Ref<rtc::RTCVideoTrack> track_;
  std::mutex mutex_;
  std::vector<Candidate> candidates_;
};

[[noreturn]] void Stop(const std::string& why) {
  std::fprintf(stderr, "%s\n", why.c_str());
  std::_Exit(2);
}

std::string Describe(End& end, bool is_offer) {
  std::promise<std::string> made;
  auto success = [&](const rtc::string sdp, const rtc::string) { made.set_value(sdp.std_string()); };
  auto failure = [](const char* error) { Stop(error); };
  auto constraints = rtc::RTCMediaConstraints::Create();
  if (is_offer)
    end.connection->CreateOffer(success, failure, constraints);
  else
    end.connection->CreateAnswer(success, failure, constraints);
  const std::string sdp = made.get_future().get();
  return sdp;
}

void Set(End& end, bool is_own, const std::string& sdp, const char* type) {
  std::promise<void> done;
  auto success = [&] { done.set_value(); };
  auto failure = [](const char* error) { Stop(error); };
  if (is_own)
    end.connection->SetLocalDescription(sdp, type, success, failure);
  else
    end.connection->SetRemoteDescription(sdp, type, success, failure);
  done.get_future().get();
}

void Connect(End& from, End& to) {
  const std::string offer = Describe(from, true);
  Set(from, true, offer, "offer");
  Set(to, false, offer, "offer");
  const std::string answer = Describe(to, false);
  Set(to, true, answer, "answer");
  Set(from, false, answer, "answer");
}

// The camera: a checkered wall that moves a little, 30 times a second.
void Film(rtc::RTCVideoSource* source, const std::atomic<bool>& runs) {
  std::vector<uint8_t> dots(kWidth * kHeight * 3 / 2, 128);
  auto next = std::chrono::steady_clock::now();
  for (int at = 0; runs; at++) {
    for (int y = 0; y < kHeight; y++)
      for (int x = 0; x < kWidth; x++)
        dots[y * kWidth + x] = ((x + at) / (kWidth / (2 * kPairs)) + y / 60) % 2 ? 200 : 60;
    const uint8_t* u = dots.data() + kWidth * kHeight;
    source->OnCapturedFrame(rtc::RTCVideoFrame::Create(
        kWidth, kHeight, dots.data(), kWidth, u, kWidth / 2, u + kWidth * kHeight / 4,
        kWidth / 2));
    next += milliseconds(33);
    std::this_thread::sleep_until(next);
  }
}

// As in guard.rs.
enum State { kRuns, kStarting, kTooSlow, kStopped };

struct Case {
  const char* name;
  bool is_clear_expected;
  // How the effect breaks: see blur_new in src/c.rs.
  int breaks;
  // How the guard has to stand at the end.
  State last;
};

const Case kCases[] = {
    // Without the guard. They show that this program finds clear pictures.
    {"nothing", true, 0, kStarting},
    {"added-late", true, 0, kRuns},
    {"taken-away", true, 0, kRuns},
    // The person chose to show their room.
    {"as-it-is", true, 0, kRuns},
    {"never-starts", false, 4, kStarting},
    {"works", false, 0, kRuns},
    {"error", false, 1, kStopped},
    {"panic", false, 2, kStopped},
    {"too-slow", false, 3, kTooSlow},
    // They look at their room in the call, and then use a color. Only they saw the room.
    {"look", false, 0, kRuns},
};

}  // namespace

int main(int count, char** arguments) {
  const Case* chosen = nullptr;
  for (const Case& one : kCases)
    if (count == 2 && one.name == std::string(arguments[1])) chosen = &one;
  if (!chosen) Stop("through nothing|added-late|taken-away|as-it-is|never-starts|works|error|panic|too-slow|look");
  const std::string name = chosen->name;

#ifdef _WIN32
  // The library leaves this to the program. Without it, the two ends never meet.
  WSADATA about;
  if (WSAStartup(MAKEWORD(2, 2), &about) != 0) Stop("the network does not start");
#endif
  rtc::LibWebRTC::Initialize();
  auto factory = rtc::LibWebRTC::CreateRTCPeerConnectionFactory();
  if (!factory || !factory->Initialize()) Stop("the library does not start");
  auto source = factory->CreateCustomVideoSource("camera", rtc::RTCMediaConstraints::Create());
  auto track = factory->CreateVideoTrack(source, "camera");

  // What the app does in native/camera_background_plugin.cc, without the app.
  const void* behind = blur_new(chosen->breaks, 30);
  if (name == "as-it-is") blur_choose(behind, 0);
  camera_background::Guard guard(blur_picture, behind);
  const bool is_guarded = name != "nothing";
  // Before anything can see the track, and before the camera gives its first picture.
  if (is_guarded && name != "added-late") source->AddProcessor(&guard);

  Watcher look;
  auto look_source = factory->CreateCustomVideoSource("look", rtc::RTCMediaConstraints::Create());
  auto look_track = factory->CreateVideoTrack(look_source, "look");
  look_track->AddRenderer(&look);
  const void* look_behind = blur_new(0, 0);

  Watcher preview, others;
  track->AddRenderer(&preview);
  End from(factory, nullptr), to(factory, &others);
  from.connection->AddTrack(track, rtc::vector<rtc::string>(std::vector<rtc::string>{"me"}));
  std::atomic<bool> films{true};
  std::thread camera([&] { Film(source, films); });
  Connect(from, to);

  // Seven seconds of a call. The effect takes two to load.
  for (int tenths = 0; tenths < 70; tenths++) {
    for (auto& [end, other] : {std::pair(&from, &to), std::pair(&to, &from)})
      for (auto& one : end->TakeCandidates())
        other->connection->AddCandidate(one->sdp_mid(), one->sdp_mline_index(), one->candidate());
    if (tenths == 20 && name == "added-late") source->AddProcessor(&guard);
    if (tenths == 30 && name == "look") {
      blur_choose(look_behind, 0);
      guard.Look(look_behind, look_source);
    }
    if (tenths == 45 && name == "look") blur_choose(look_behind, 0x02205C5F);
    if (tenths == 50 && name == "look") {
      guard.UseLook();
      behind = look_behind;
    }
    if (tenths == 45 && name == "taken-away") source->RemoveProcessor(&guard);
    sleep_for(milliseconds(100));
  }
  films = false;
  camera.join();
  sleep_for(milliseconds(300));
  track->RemoveRenderer(&preview);
  from.Close();
  to.Close();
  if (is_guarded) source->RemoveProcessor(&guard);

  look_track->RemoveRenderer(&look);

  const char* const states[] = {"runs", "is starting", "is too slow", "has stopped"};
  const int state = blur_state(behind);
  std::printf("%-12s preview %3d, %3d clear, most %2d %% | others %3d, %3d clear, most %2d %% | "
              "the effect %s",
              chosen->name, preview.all.load(), preview.clear.load(), preview.most.load(),
              others.all.load(), others.clear.load(), others.most.load(), states[state]);
  bool is_right = state == chosen->last || !is_guarded;
  for (const Watcher* one : {&preview, &others}) {
    is_right &= (one->clear > 0) == chosen->is_clear_expected;
    // They must have seen enough for that to mean something, and nothing if it never starts.
    is_right &= name == "never-starts" ? one->all == 0 : one->all >= 20;
  }
  if (name == "look") {
    std::printf(" | the look %d, %d clear", look.all.load(), look.clear.load());
    is_right &= look.clear > 20 && look.all > look.clear;
  }
  std::printf(" | %s\n", is_right ? "as expected" : "WRONG");
  std::fflush(stdout);
  // The library's own threads may outlive the factory.
  std::_Exit(is_right ? 0 : 1);
}
