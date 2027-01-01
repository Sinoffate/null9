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
#include <map>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#include "libwebrtc.h"
#include "rtc_peerconnection.h"
#include "rtc_peerconnection_factory.h"

namespace rtc = libwebrtc;
using std::chrono::milliseconds;
using std::this_thread::sleep_for;
template <typename T>
using Ref = rtc::scoped_refptr<T>;

extern "C" {
struct BlurPart {
  const uint8_t* dots;
  int32_t stride;
};
void* blur_new(uint32_t limit);
void blur_start(const void* guard, int32_t breaks, uint32_t after);
int32_t blur_picture(const void* guard, const BlurPart* parts, int32_t width,
                     int32_t height, uint8_t* out, size_t length);
void blur_free(void* guard);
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

// The guard, in the place where it would sit in the app.
class Processor : public rtc::RTCVideoProcessor {
 public:
  Processor() : guard_(blur_new(33)) {}
  ~Processor() override { blur_free(guard_); }

  void Start(int breaks) { blur_start(guard_, breaks, 30); }

  Ref<rtc::RTCVideoFrame> Process(Ref<rtc::RTCVideoFrame> frame) override {
    const int width = frame->width(), height = frame->height();
    const int half_width = (width + 1) / 2, half_height = (height + 1) / 2;
    const size_t size = size_t(width) * height;
    const size_t half = size_t(half_width) * half_height;
    std::vector<uint8_t> out(size + 2 * half);
    const BlurPart parts[3] = {{frame->DataY(), frame->StrideY()},
                               {frame->DataU(), frame->StrideU()},
                               {frame->DataV(), frame->StrideV()}};
    const int shown = blur_picture(guard_, parts, width, height, out.data(), out.size());
    // No picture at all is always better than the one that came in.
    if (shown < 0) return nullptr;
    {
      std::lock_guard<std::mutex> lock(mutex);
      seen[shown]++;
    }
    return rtc::RTCVideoFrame::Create(
        width, height, out.data(), width, out.data() + size, half_width,
        out.data() + size + half, half_width);
  }

  std::mutex mutex;
  std::map<int, int> seen;

 private:
  void* guard_;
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

struct Case {
  const char* name;
  bool is_clear_expected;
  // What the guard has to have shown last: see Shown in guard.rs.
  int last;
};

const Case kCases[] = {
    // Without the guard. They show that this program finds clear pictures.
    {"nothing", true, -1},
    {"added-late", true, 0},
    {"taken-away", true, 0},
    {"never-starts", false, 1},
    {"works", false, 0},
    {"error", false, 3},
    {"panic", false, 3},
    {"too-slow", false, 2},
};

}  // namespace

int main(int count, char** arguments) {
  const Case* chosen = nullptr;
  for (const Case& one : kCases)
    if (count == 2 && one.name == std::string(arguments[1])) chosen = &one;
  if (!chosen) Stop("through nothing|added-late|taken-away|never-starts|works|error|panic|too-slow");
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

  Processor processor;
  const bool is_guarded = name != "nothing";
  // Before anything can see the track, and before the camera gives its first picture.
  if (is_guarded && name != "added-late") source->AddProcessor(&processor);

  Watcher preview, others;
  track->AddRenderer(&preview);
  End from(factory, nullptr), to(factory, &others);
  from.connection->AddTrack(track, rtc::vector<rtc::string>(std::vector<rtc::string>{"me"}));
  std::atomic<bool> films{true};
  std::thread camera([&] { Film(source, films); });
  Connect(from, to);

  // Seven seconds of a call. The effect starts after two, as if the model took that long.
  for (int tenths = 0; tenths < 70; tenths++) {
    for (auto& [end, other] : {std::pair(&from, &to), std::pair(&to, &from)})
      for (auto& one : end->TakeCandidates())
        other->connection->AddCandidate(one->sdp_mid(), one->sdp_mline_index(), one->candidate());
    if (tenths == 20 && name == "added-late") source->AddProcessor(&processor);
    if (tenths == 20 && is_guarded && name != "never-starts")
      processor.Start(name == "error" ? 1 : name == "panic" ? 2 : name == "too-slow" ? 3 : 0);
    if (tenths == 45 && name == "taken-away") source->RemoveProcessor(&processor);
    sleep_for(milliseconds(100));
  }
  films = false;
  camera.join();
  sleep_for(milliseconds(300));
  track->RemoveRenderer(&preview);
  from.Close();
  to.Close();
  if (is_guarded) source->RemoveProcessor(&processor);

  std::printf("%-12s preview %3d, %3d clear, most %2d %% | others %3d, %3d clear, most %2d %% | guard:",
              chosen->name, preview.all.load(), preview.clear.load(), preview.most.load(),
              others.all.load(), others.clear.load(), others.most.load());
  const char* const names[] = {"person", "not yet", "too slow", "failed"};
  for (auto [shown, times] : processor.seen) std::printf(" %d %s", times, names[shown]);
  const bool is_clear = preview.clear > 0 || others.clear > 0;
  // Both must have seen enough for that to mean something.
  const bool is_right = is_clear == chosen->is_clear_expected && preview.all > 100 &&
                        others.all > 100 &&
                        (chosen->last < 0 || processor.seen.count(chosen->last) > 0);
  std::printf(" | %s\n", is_right ? "as expected" : "WRONG");
  std::fflush(stdout);
  // The library's own threads may outlive the factory.
  std::_Exit(is_right ? 0 : 1);
}
