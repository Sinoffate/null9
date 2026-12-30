// Three voices from one connection to another in this process, played on the usual speaker.
// Usage: trial <plain|hook|placed> <seconds> [stereo-sender]
#ifdef _WIN32
#include <winsock2.h>
#pragma comment(lib, "ws2_32.lib")
#endif
#include <atomic>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <map>
#include <mutex>
#include <string>
#include <thread>
#include <vector>
#include <algorithm>
#include "libwebrtc.h"
#include "rtc_audio_processing.h"
#include "rtc_audio_device.h"
#include "rtc_logging.h"
#include "rtc_peerconnection.h"
#include "base/refcountedobject.h"
using namespace libwebrtc;
using Clock = std::chrono::steady_clock;
static double Now() { return std::chrono::duration<double, std::milli>(Clock::now().time_since_epoch()).count(); }
constexpr double kPi = 3.14159265358979323846;

static const double kDegrees[3] = {-90, 0, 90};
static const double kTones[3] = {500, 1100, 2300};
// One ear of a round head (Brown and Duda 1998): the far one hears a voice up to 0.66 ms
// later and with fewer high tones. Nothing here waits for later sound.
struct Ear {
  float past[64] = {}; int at = 0; double wait = 0, b0 = 1, b1 = 0, a1 = 0, x1 = 0, y1 = 0;
  void Turn(double degrees_from_ear, double rate) {
    double t = degrees_from_ear * kPi / 180, r = 0.0875, c = 343;
    wait = (t < kPi / 2 ? r / c * (1 - std::cos(t)) : r / c * (1 + t - kPi / 2)) * rate;
    double alpha = 1.05 + 0.95 * std::cos(t / (150.0 / 180 * kPi) * kPi), w = c / r, k = 2 * rate;
    b0 = (alpha * k + 2 * w) / (k + 2 * w); b1 = (2 * w - alpha * k) / (k + 2 * w); a1 = (2 * w - k) / (k + 2 * w);
  }
  float Next(float x) {
    past[at & 63] = x; int w = (int)wait; double f = wait - w;
    double d = past[(at - w) & 63] * (1 - f) + past[(at - w - 1) & 63] * f; at++;
    double y = b0 * d + b1 * x1 - a1 * y1; x1 = d; y1 = y; return (float)y;
  }
};
static double g_level = 5000; static std::string g_mode;

// Filled by the sinks and emptied by the hook, both in the same pull of the speaker.
struct Mix {
  std::mutex m;
  std::vector<float> l = std::vector<float>(4800), r = std::vector<float>(4800);
  std::atomic<int> sinks{0}, hooks{0}, order_ok{0}, rate{0}, chans{0}, bands{0}, frames{0}, bufsize{0};
  std::atomic<int> sink_rate{0}, sink_ch{0}, sink_n{0};
  std::atomic<int> since{0};
  std::atomic<size_t> sink_thread{0}, hook_thread{0};
  std::atomic<double> max_gap_us{0}, work_us{0};
  double first = 0;
} mix;
static size_t Tid() { return std::hash<std::thread::id>()(std::this_thread::get_id()); }

static bool g_inplace = false; static int g_zero, g_tail; static std::map<const void*, int> g_ptrs, g_zero_ptrs;
 static std::atomic<int> g_seen_ch{0};
struct Sink : AudioTrackSink {
  int i; Ear l, r; std::atomic<bool> on{true}; explicit Sink(int i) : i(i) {
    l.Turn(std::fabs(kDegrees[i] + 90), 48000); r.Turn(std::fabs(kDegrees[i] - 90), 48000); }
  void OnData(const void* d, int bits, int rate, size_t ch, size_t n) override {
    auto t0 = Clock::now();
    if (g_inplace) {
      g_seen_ch = (int)ch; mix.sinks++; mix.sink_rate = rate; mix.sink_ch = (int)ch; mix.sink_n = (int)n;
      if (ch != 2) return;
      { bool zero = true; const int16_t* z = static_cast<const int16_t*>(d); for (size_t k = 0; k < 2 * n && zero; k++) zero = z[k] == 0;
        if (i == 0) { if (zero) { g_zero++; g_zero_ptrs[d]++; } else g_ptrs[d]++; }
        if (zero) { if (getenv("LOOK") && std::abs(l.y1) > 1) g_tail++; return; } }
      // The library gives its own frame here, before volume, mixing, limiter and echo removal.
      auto* w = static_cast<int16_t*>(const_cast<void*>(d));
      for (size_t k = 0; k < n; k++) { float v = (w[2 * k] + w[2 * k + 1]) / 2.f, a = l.Next(v), b = r.Next(v); if (!on) continue;
        w[2 * k] = (int16_t)std::clamp(a, -32768.f, 32767.f); w[2 * k + 1] = (int16_t)std::clamp(b, -32768.f, 32767.f); }
      mix.work_us = mix.work_us + std::chrono::duration<double, std::micro>(Clock::now() - t0).count(); return;
    }
    const int16_t* s = static_cast<const int16_t*>(d);
    std::lock_guard<std::mutex> g(mix.m);
    if (mix.since++ == 0) mix.first = Now();
    mix.sinks++; mix.sink_rate = rate; mix.sink_ch = (int)ch; mix.sink_n = (int)n; mix.sink_thread = Tid();
    for (size_t k = 0; k < n && k < mix.l.size(); k++) {
      float v = 0; for (size_t c = 0; c < ch; c++) v += s[k * ch + c]; v /= ch;
      if (!on) v = 0; mix.l[k] += l.Next(v); mix.r[k] += r.Next(v);
    }
    mix.work_us = mix.work_us + std::chrono::duration<double, std::micro>(Clock::now() - t0).count();
  }
};
static std::vector<Sink*> g_sinks;
struct Other : AudioTrackSink { double sum = 0, diff = 0; void OnData(const void* d, int, int, size_t ch, size_t n) override { auto* s = (const int16_t*)d; if (ch == 2) for (size_t k = 0; k < n; k++) { sum += std::abs(s[2*k]); diff += std::abs(s[2*k] - s[2*k+1]); } } };
static Other g_before, g_after;
struct Hook : RTCAudioProcessing::CustomProcessing {
  bool add, limit = !getenv("NO_LIMIT"); float gain = 1; explicit Hook(bool a) : add(a) {}
  // All 10 ms are here already, so it can turn down before a peak without waiting.
  void Limit(float* b, int n) {
    constexpr int kParts = 20; const int len = n / kParts; float want[kParts + 1];
    for (int p = 0; p < kParts; p++) {
      float peak = 1; for (int k = p * len; k < (p + 1) * len; k++) peak = std::max({peak, std::fabs(b[k]), std::fabs(b[n + k])});
      want[p] = std::min(1.f, 32000.f / peak);
    }
    want[kParts] = want[kParts - 1];
    float g = std::min(gain, want[0]);
    for (int p = 0; p < kParts; p++) {
      float to = std::min({want[p], want[p + 1], g + 0.0025f});
      for (int k = 0; k < len; k++) { float h = g + (to - g) * k / len; b[p * len + k] *= h; b[n + p * len + k] *= h; }
      g = to;
    }
    gain = g;
  }
  void Initialize(int rate, int ch) override { mix.rate = rate; mix.chans = ch; printf("hook: %d Hz, %d channels\n", rate, ch); fflush(stdout); }
  void Process(int bands, int frames, int size, float* b) override {
    std::lock_guard<std::mutex> g(mix.m);
    mix.hooks++; mix.bands = bands; mix.frames = frames; mix.bufsize = size; mix.hook_thread = Tid();
    if (mix.since == 3) mix.order_ok++;
    if (mix.since > 0) mix.max_gap_us = std::max(mix.max_gap_us.load(), (Now() - mix.first) * 1000);
    mix.since = 0;
    if (add) for (int k = 0; k < frames; k++) {
      if (mix.chans > 1) { b[k] += mix.l[k]; b[frames + k] += mix.r[k]; }
      else b[k] += (mix.l[k] + mix.r[k]) / 2;
    }
    if (add && mix.chans > 1 && limit) Limit(b, frames);
    std::fill(mix.l.begin(), mix.l.end(), 0.f); std::fill(mix.r.begin(), mix.r.end(), 0.f);
  }
  void Reset(int) override {} void Release() override {}
};
struct MicHook : RTCAudioProcessing::CustomProcessing {
  FILE* f = nullptr; void Initialize(int r, int c) override { printf("mic: %d Hz %d ch\n", r, c); }
  void Process(int, int n, int, float* b) override { std::vector<int16_t> o(n); for (int k = 0; k < n; k++) o[k] = (int16_t)std::clamp(b[k], -32768.f, 32767.f); fwrite(o.data(), 2, n, f); fflush(f); }
  void Reset(int) override {} void Release() override {}
};
static MicHook g_mic;
struct Obs : RTCPeerConnectionObserver {
  scoped_refptr<RTCPeerConnection> other;
  std::mutex m; std::vector<scoped_refptr<RTCIceCandidate>> cands;
  std::vector<scoped_refptr<RTCMediaTrack>> tracks;
  void OnSignalingState(RTCSignalingState) override {}
  void OnPeerConnectionState(RTCPeerConnectionState s) override { printf("state %d\n", s); }
  void OnIceGatheringState(RTCIceGatheringState) override {}
  void OnIceConnectionState(RTCIceConnectionState) override {}
  void OnIceCandidate(scoped_refptr<RTCIceCandidate> c) override { std::lock_guard<std::mutex> g(m); cands.push_back(c); }
  void OnAddStream(scoped_refptr<RTCMediaStream>) override {}
  void OnRemoveStream(scoped_refptr<RTCMediaStream>) override {}
  void OnDataChannel(scoped_refptr<RTCDataChannel>) override {}
  void OnRenegotiationNeeded() override {}
  void OnTrack(scoped_refptr<RTCRtpTransceiver>) override {}
  void OnAddTrack(vector<scoped_refptr<RTCMediaStream>>, scoped_refptr<RTCRtpReceiver> r) override { std::lock_guard<std::mutex> g(m); tracks.push_back(r->track()); }
  void OnRemoveTrack(scoped_refptr<RTCRtpReceiver>) override {}
};
static std::string Describe(scoped_refptr<RTCPeerConnection> pc, bool offer, scoped_refptr<RTCMediaConstraints> c) {
  std::atomic<bool> done{false}; std::string sdp;
  auto ok = [&](const string s, const string) { sdp = s.std_string(); done = true; };
  auto bad = [&](const char* e) { printf("sdp failed %s\n", e); done = true; };
  if (offer) pc->CreateOffer(ok, bad, c); else pc->CreateAnswer(ok, bad, c);
  while (!done) std::this_thread::sleep_for(std::chrono::milliseconds(5));
  return sdp;
}
static void Set(scoped_refptr<RTCPeerConnection> pc, bool local, const std::string& sdp, const char* type) {
  std::atomic<bool> done{false};
  auto ok = [&]() { done = true; }; auto bad = [&](const char* e) { printf("set failed %s\n", e); done = true; };
  if (local) pc->SetLocalDescription(sdp, type, ok, bad); else pc->SetRemoteDescription(sdp, type, ok, bad);
  while (!done) std::this_thread::sleep_for(std::chrono::milliseconds(5));
}
int main(int argc, char** argv) {
  std::string mode = argc > 1 ? argv[1] : "plain"; double seconds = argc > 2 ? atof(argv[2]) : 8;
  if (getenv("LOGS")) LibWebRTCLogging::setLogSink(RTCLoggingSeverity::Verbose, [](const string& m) { printf("LOG %s\n", m.std_string().c_str()); fflush(stdout); });
#ifdef _WIN32
  if (getenv("WSA")) { WSADATA w; printf("sinks: winsock %d\n", WSAStartup(MAKEWORD(2, 2), &w)); }
#endif
  LibWebRTC::Initialize();
  auto factory = LibWebRTC::CreateRTCPeerConnectionFactory(); factory->Initialize();
  auto dev = factory->GetAudioDevice(); printf("speakers: %d\n", dev->PlayoutDevices());
  static Hook hook(mode == "placed");
  g_inplace = mode == "inplace"; if (mode == "hook" || mode == "placed") factory->GetAudioProcessing()->SetRenderPreProcessing(&hook);
  RTCConfiguration cfg; if (getenv("NOV6")) cfg.disable_ipv6 = true; if (getenv("NOTCP")) cfg.tcp_candidate_policy = TcpCandidatePolicy::kTcpCandidatePolicyDisabled; if (getenv("BUNDLE")) cfg.bundle_policy = kBundlePolicyMaxBundle; auto cons = RTCMediaConstraints::Create();
  auto a = factory->Create(cfg, cons), b = factory->Create(cfg, cons);
  static Obs oa, ob; a->RegisterRTCPeerConnectionObserver(&oa); b->RegisterRTCPeerConnectionObserver(&ob);
  std::vector<scoped_refptr<RTCAudioSource>> src; std::vector<scoped_refptr<RTCAudioTrack>> tr;
  bool g_mode_echo = argc > 3 && (!strcmp(argv[3], "echo") || !strcmp(argv[3], "high"));
  RTCAudioOptions opt; opt.echo_cancellation = g_mode_echo; opt.auto_gain_control = opt.noise_suppression = opt.highpass_filter = false; // opt.auto_gain_control = opt.noise_suppression = opt.highpass_filter = false;
  for (int i = 0; i < 3; i++) {
    std::string id = "voice" + std::to_string(i);
    src.push_back(factory->CreateAudioSource(id, RTCAudioSource::kCustom, opt));
    tr.push_back(factory->CreateAudioTrack(src[i], id));
    std::vector<string> ids{string(id)}; a->AddTrack(tr[i], ids);
  }
  g_mode = argc > 3 ? argv[3] : "sides";
  if (g_mode == "echo" || (g_mode == "high" && !getenv("NOMIC"))) {
    g_mic.f = fopen((mode + ".mic").c_str(), "wb"); factory->GetAudioProcessing()->SetCapturePostProcessing(&g_mic);
    RTCAudioOptions on; on.echo_cancellation = true; on.auto_gain_control = on.noise_suppression = on.highpass_filter = false;
    src.push_back(factory->CreateAudioSource("mic", RTCAudioSource::kMicrophone, on)); tr.push_back(factory->CreateAudioTrack(src[3], "voice9"));
    std::vector<string> ids{string("mic")}; a->AddTrack(tr[3], ids);
  }
  // Each side gets the other's description only once all its candidates are in it.
  auto wait = [](auto pc) { for (int w = 0; w < 100 && pc->ice_gathering_state() != RTCIceGatheringStateComplete; w++) std::this_thread::sleep_for(std::chrono::milliseconds(100)); printf("sinks: gathering %d\n", pc->ice_gathering_state()); };
  auto local = [](auto pc) { std::atomic<bool> done{false}; std::string sdp;
    pc->GetLocalDescription([&](const char* x, const char*) { sdp = x; done = true; }, [&](const char* e) { printf("get failed %s\n", e); done = true; });
    while (!done) std::this_thread::sleep_for(std::chrono::milliseconds(5)); return sdp; };
  Set(a, true, Describe(a, true, cons), "offer"); wait(a); std::string offer = local(a);
  Set(b, false, offer, "offer"); std::string answer = Describe(b, false, cons);
  auto add = [&](std::string more) { for (size_t p = 0; (p = answer.find("useinbandfec=1", p)) != std::string::npos; p += 14 + more.size()) answer.insert(p + 14, more); };
  if (g_inplace || getenv("STEREO")) add(";stereo=1");
  Set(b, true, answer, "answer"); wait(b); answer = local(b);
  if (getenv("KBPS")) add(";maxaveragebitrate=" + std::string(getenv("KBPS")) + "000");
  Set(a, false, answer, "answer"); if (getenv("LOGS")) printf("%s\n%s\n", offer.c_str(), answer.c_str());
  { size_t p = 0; std::string all = offer + answer; int n = 0; while ((p = all.find("candidate:", p)) != std::string::npos) { p++; n++; } printf("sinks: candidates %d, stereo %d\n", n, answer.find("stereo=1") != std::string::npos); }
  for (int w = 0; w < 100 && b->ice_connection_state() != RTCIceConnectionStateConnected && b->ice_connection_state() != RTCIceConnectionStateCompleted; w++) std::this_thread::sleep_for(std::chrono::milliseconds(100));
  printf("sinks: ice %d %d connection %d %d tracks %d\n", a->ice_connection_state(), b->ice_connection_state(), a->peer_connection_state(), b->peer_connection_state(), (int)ob.tracks.size());
  std::map<std::string, int> place;
  if (mode == "placed" || g_inplace) for (auto& t : ob.tracks) {
    int i = t->id().std_string().back() - '0'; if (i > 2) continue;
    auto* at = static_cast<RTCAudioTrack*>(t.get()); auto* q = new Sink(i); g_sinks.push_back(q); if (i == 0) at->AddSink(&g_before); at->AddSink(q); if (i == 0) at->AddSink(&g_after); if (getenv("VOL")) at->SetVolume(atof(getenv("VOL"))); if (!g_inplace) at->SetVolume(0);
  }
  for (auto& t : ob.tracks) if (t->id().std_string().back() == '9') static_cast<RTCAudioTrack*>(t.get())->SetVolume(0);
  static float low[3]; static uint32_t seed[3] = {1, 2, 3};
  // Each voice is a tone that comes and goes, one after the other and then all together.
  std::vector<int16_t> buf(480); long n = 0; auto start = Clock::now();
  for (int block = 0; block < seconds * 100; block++) {
    // Every 3 seconds the other way, to compare them in one call.
    if (g_mode == "delay" && (mode == "placed" || g_inplace) && block % 300 == 210) { bool on = block / 300 % 2; for (auto* q : g_sinks) q->on = on; for (auto& t : ob.tracks) static_cast<RTCAudioTrack*>(t.get())->SetVolume(on && !g_inplace ? 0 : 1); }
    for (int i = 0; i < 3; i++) {
      for (int k = 0; k < 480; k++) { double t = (n + k) / 48000.0; int part = (int)(t * 2) % 4;
        if (g_mode == "loud") buf[k] = (int16_t)(26000 * std::sin(2 * kPi * 440 * t));
        else if (g_mode == "echo") { seed[i] = seed[i] * 1664525 + 1013904223; float w = (int32_t)seed[i] / 2147483648.f; low[i] += 0.25f * (w - low[i]);
          double g = std::max(0.0, std::sin(2 * kPi * (2.1 + 0.9 * i) * t)) * (std::fmod(t + i * 1.3, 4) < 2.2); buf[k] = (int16_t)(14000 * low[i] * g); }
        else if (g_mode == "high" && getenv("NOISE")) { static uint32_t z = 7; z = z * 1664525 + 1013904223; buf[k] = i ? 0 : (int16_t)((int32_t)z / 2147483648.0 * 6000); }
        else if (g_mode == "high") buf[k] = i ? 0 : (int16_t)(5000 * std::sin(2 * kPi * 4000 * t) + 5000 * std::sin(2 * kPi * (getenv("HZ") ? atof(getenv("HZ")) : 18000) * t));
        else if (g_mode == "delay") { double u = std::fmod(t, 0.25); buf[k] = i == 0 && u < 0.02 ? (int16_t)(12000 * std::sin(kPi * u / 0.02) * std::sin(2 * kPi * (500 * u + 75000 * u * u))) : 0; }
        else buf[k] = (part == i || part == 3) ? (int16_t)(5000 * std::sin(2 * kPi * kTones[i] * t)) : 0; }
      src[i]->CaptureFrame(buf.data(), 16, 48000, 1, 480);
    }
    n += 480; std::this_thread::sleep_until(start + std::chrono::milliseconds(10) * (block + 1));
  }
  printf("sinks %d (%d Hz, %d ch, %d frames) hooks %d (%d Hz, %d ch, bands %d frames %d size %d) all three before hook %d, same thread %d, longest first sink to hook %.0f us, work per voice %.2f us\n",
    mix.sinks.load(), mix.sink_rate.load(), mix.sink_ch.load(), mix.sink_n.load(), mix.hooks.load(), mix.rate.load(), mix.chans.load(), mix.bands.load(), mix.frames.load(), mix.bufsize.load(),
    mix.order_ok.load(), mix.sink_thread == mix.hook_thread, mix.max_gap_us.load(), mix.work_us / std::max(1, mix.sinks.load()));
  if (getenv("LOOK")) {
    a->Close(); std::this_thread::sleep_for(std::chrono::seconds(6));
    printf("sinks silent frames %d, of them right after sound %d\n", g_zero, g_tail);
    for (auto& p : g_ptrs) printf("sinks sound at %p %d times\n", p.first, p.second);
    for (auto& p : g_zero_ptrs) { printf("sinks silence at %p %d times ", p.first, p.second);
      FILE* f = fopen("/proc/self/maps", "r"); char line[512]; unsigned long lo, hi; while (f && fgets(line, sizeof line, f)) if (sscanf(line, "%lx-%lx", &lo, &hi) == 2 && (unsigned long)p.first >= lo && (unsigned long)p.first < hi) printf("%.80s", line + 0); if (f) fclose(f); printf("\n"); }
  }
  if (g_inplace) printf("another sink added before ours: difference between ears %.2f, after ours: %.2f\n", g_before.diff / (g_before.sum + 1), g_after.diff / (g_after.sum + 1));
  fflush(stdout); std::_Exit(0);
}
