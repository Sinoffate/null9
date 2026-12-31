// A call within one program. One side sends a voice and a stream with picture and sound. The
// other plays the voice on the usual speaker through WebRTC and the stream on a second device
// through SecondPlayer, and records its microphone.
//
// Writes <out>.heard.raw (what the others would hear) and <out>.log. The README says the rest.
#include <atomic>
#include <chrono>
#include <cmath>
#include <condition_variable>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <map>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#include "api/audio/builtin_audio_processing_builder.h"
#include "api/audio/create_audio_device_module.h"
#include "api/audio_codecs/builtin_audio_decoder_factory.h"
#include "api/audio_codecs/builtin_audio_encoder_factory.h"
#include "api/create_peerconnection_factory.h"
#include "api/environment/environment_factory.h"
#include "api/make_ref_counted.h"
#include "api/media_stream_interface.h"
#include "api/notifier.h"
#include "api/peer_connection_interface.h"
#include "api/video/i420_buffer.h"
#include "api/video_codecs/video_decoder_factory_template.h"
#include "api/video_codecs/video_decoder_factory_template_libvpx_vp8_adapter.h"
#include "api/video_codecs/video_encoder_factory_template.h"
#include "api/video_codecs/video_encoder_factory_template_libvpx_vp8_adapter.h"
#include "device.h"
#include "media/base/adapted_video_track_source.h"
#include "modules/audio_processing/audio_buffer.h"
#include "rtc_base/ssl_adapter.h"
#include "rtc_base/thread.h"
#include "rtc_base/time_utils.h"
#include "told_echo_removal.h"

#ifdef _WIN32
#include <winsock2.h>
#include <mmsystem.h>
#include "own_echo_removal.h"
#endif

using namespace webrtc;
using second_device::kPiece;
using second_device::Told;
using SteadyClock = std::chrono::steady_clock;

namespace {

std::map<std::string, std::string> options;
FILE* log_file = nullptr;

double Seconds() {
  return std::chrono::duration<double>(SteadyClock::now().time_since_epoch()).count();
}

bool Has(const char* name) { return options.count(name) != 0; }

std::string Text(const char* name, const char* otherwise) {
  return Has(name) ? options[name] : otherwise;
}

double Number(const char* name, double otherwise) {
  return Has(name) ? atof(options[name].c_str()) : otherwise;
}

void Log(const char* what, double value) {
  static std::mutex mutex;
  std::lock_guard<std::mutex> lock(mutex);
  fprintf(log_file, "%.6f %s %.6f\n", Seconds(), what, value);
  fflush(log_file);
}

[[noreturn]] void Fail(const std::string& why) {
  printf("failed: %s\n", why.c_str());
  fflush(stdout);
  std::_Exit(1);
}

// Two channels at 48 kHz, played over and over. Nothing without a file.
std::vector<int16_t> Load(const std::string& path) {
  std::vector<int16_t> sound;
  if (path.empty())
    return sound;
  FILE* file = fopen(path.c_str(), "rb");
  if (file == nullptr)
    Fail("can't open " + path);
  int16_t piece[4096];
  for (size_t got; (got = fread(piece, 2, 4096, file)) > 0;)
    sound.insert(sound.end(), piece, piece + got);
  fclose(file);
  sound.resize(sound.size() / (kPiece * 2) * (kPiece * 2));
  return sound;
}

class SentSound : public Notifier<AudioSourceInterface> {
 public:
  explicit SentSound(std::vector<int16_t> sound) : sound_(std::move(sound)) {}
  SourceState state() const override { return kLive; }
  bool remote() const override { return false; }
  const AudioOptions options() const override {
    AudioOptions off;
    off.echo_cancellation = off.auto_gain_control = off.noise_suppression =
        off.highpass_filter = false;
    return off;
  }
  void AddSink(AudioTrackSinkInterface* sink) override {
    std::lock_guard<std::mutex> lock(mutex_);
    sinks_.push_back(sink);
  }
  void RemoveSink(AudioTrackSinkInterface* sink) override {
    std::lock_guard<std::mutex> lock(mutex_);
    std::erase(sinks_, sink);
  }
  void Send(size_t block) {
    if (sound_.empty())
      return;
    const int16_t* piece = &sound_[block * kPiece * 2 % sound_.size()];
    std::lock_guard<std::mutex> lock(mutex_);
    for (AudioTrackSinkInterface* sink : sinks_)
      sink->OnData(piece, 16, second_device::kRate, 2, kPiece);
  }

 private:
  const std::vector<int16_t> sound_;
  std::mutex mutex_;
  std::vector<AudioTrackSinkInterface*> sinks_;
};

// Dark, with a white flash of 200 ms every 5 seconds. The sound beeps at the same moment.
class SentPicture : public AdaptedVideoTrackSource {
 public:
  SourceState state() const override { return kLive; }
  bool remote() const override { return false; }
  bool is_screencast() const override { return false; }
  std::optional<bool> needs_denoising() const override { return false; }
  void Send(bool is_flash) {
    auto picture = I420Buffer::Create(320, 180);
    memset(picture->MutableDataY(), is_flash ? 235 : 16, picture->StrideY() * 180);
    memset(picture->MutableDataU(), 128, picture->StrideU() * 90);
    memset(picture->MutableDataV(), 128, picture->StrideV() * 90);
    OnFrame(VideoFrame::Builder()
                .set_video_frame_buffer(picture)
                .set_timestamp_us(TimeMicros())
                .build());
  }
};

class SeenPicture : public VideoSinkInterface<VideoFrame> {
 public:
  void OnFrame(const VideoFrame& frame) override {
    const auto picture = frame.video_frame_buffer()->ToI420();
    const bool is_flash =
        picture->DataY()[picture->StrideY() * (picture->height() / 2) + picture->width() / 2] > 120;
    if (is_flash && !was_flash_)
      Log("flash", 0);
    was_flash_ = is_flash;
  }

 private:
  bool was_flash_ = false;
};

// The stream's sound, just before WebRTC mixes it. The mixer gets it with a volume of 0.
class TakenStream : public AudioTrackSinkInterface {
 public:
  TakenStream(std::vector<second_device::SecondPlayer*> players,
              second_device::ToldEchoRemoval* removal)
      : players_(std::move(players)), removal_(removal) {}
  void OnData(const void* data, int bits, int rate, size_t channels,
              size_t frames) override {
    if (bits != 16 || rate != second_device::kRate || frames != kPiece) {
      if (!complained_)
        Log("stream_in_another_form", rate);
      complained_ = true;
      return;
    }
    const auto* in = static_cast<const int16_t*>(data);
    int16_t both[kPiece * 2];
    for (size_t i = 0; i < kPiece; ++i) {
      both[2 * i] = in[i * channels];
      both[2 * i + 1] = in[i * channels + channels - 1];
    }
    for (auto* player : players_)
      player->Push(both, kPiece, Seconds());
    removal_->AddSecond(both);
  }

 private:
  const std::vector<second_device::SecondPlayer*> players_;
  second_device::ToldEchoRemoval* const removal_;
  bool complained_ = false;
};

// What comes out of the microphone after everything that WebRTC does to it.
class Heard : public CustomProcessing {
 public:
  explicit Heard(const std::string& path) : file_(fopen(path.c_str(), "wb")) {}
  ~Heard() override { fclose(file_); }
  void Initialize(int rate, int channels) override { Log("microphone_rate", rate); }
  std::string ToString() const override { return "Heard"; }
  void Process(AudioBuffer* audio) override {
    if (!has_begun_)
      Log("heard_begins", static_cast<double>(audio->num_frames()));
    has_begun_ = true;
    std::vector<int16_t> out(audio->num_frames());
    for (size_t i = 0; i < out.size(); ++i)
      out[i] = static_cast<int16_t>(
          std::clamp(audio->channels()[0][i], -32768.f, 32767.f));
    fwrite(out.data(), 2, out.size(), file_);
  }

 private:
  FILE* const file_;
  bool has_begun_ = false;
};

class Side : public PeerConnectionObserver {
 public:
  void OnSignalingChange(PeerConnectionInterface::SignalingState) override {}
  void OnDataChannel(scoped_refptr<DataChannelInterface>) override {}
  void OnIceGatheringChange(PeerConnectionInterface::IceGatheringState s) override {
    if (s == PeerConnectionInterface::kIceGatheringComplete)
      gathered = true;
  }
  void OnIceCandidate(const IceCandidate*) override {}
  void OnConnectionChange(PeerConnectionInterface::PeerConnectionState s) override {
    if (s == PeerConnectionInterface::PeerConnectionState::kConnected)
      connected = true;
  }
  void OnAddTrack(scoped_refptr<RtpReceiverInterface> receiver,
                  const std::vector<scoped_refptr<MediaStreamInterface>>&) override {
    std::lock_guard<std::mutex> lock(mutex);
    receivers.push_back(receiver);
  }
  std::atomic<bool> gathered{false}, connected{false};
  std::mutex mutex;
  std::vector<scoped_refptr<RtpReceiverInterface>> receivers;
  scoped_refptr<PeerConnectionInterface> connection;
};

void WaitFor(const std::atomic<bool>& what, const char* name) {
  for (int i = 0; i < 1500 && !what; ++i)
    std::this_thread::sleep_for(std::chrono::milliseconds(10));
  if (!what)
    Fail(std::string("no answer: ") + name);
}

class Made : public CreateSessionDescriptionObserver {
 public:
  void OnSuccess(SessionDescriptionInterface* made) override {
    made->ToString(&text);
    delete made;
    done = true;
  }
  void OnFailure(RTCError error) override { Fail(error.message()); }
  std::string text;
  std::atomic<bool> done{false};
};

class WasSet : public SetLocalDescriptionObserverInterface,
               public SetRemoteDescriptionObserverInterface {
 public:
  void OnSetLocalDescriptionComplete(RTCError error) override { Done(error); }
  void OnSetRemoteDescriptionComplete(RTCError error) override { Done(error); }
  void Done(const RTCError& error) {
    if (!error.ok())
      Fail(error.message());
    done = true;
  }
  std::atomic<bool> done{false};
};

// Makes an offer or answer with all its addresses in it.
std::string Describe(Side& side, SdpType type) {
  auto made = make_ref_counted<Made>();
  if (type == SdpType::kOffer)
    side.connection->CreateOffer(made.get(), {});
  else
    side.connection->CreateAnswer(made.get(), {});
  WaitFor(made->done, "description");
  std::string text = made->text;
  // Two channels, as the app asks for with the sound of a share.
  for (size_t at = 0; (at = text.find("useinbandfec=1", at)) != std::string::npos; at += 14)
    text.insert(at + 14, ";stereo=1;sprop-stereo=1;maxaveragebitrate=128000");
  auto set = make_ref_counted<WasSet>();
  side.connection->SetLocalDescription(CreateSessionDescription(type, text),
                                       scoped_refptr<SetLocalDescriptionObserverInterface>(set.get()));
  WaitFor(set->done, "local description");
  WaitFor(side.gathered, "addresses");
  side.connection->local_description()->ToString(&text);
  return text;
}

void Take(Side& side, SdpType type, const std::string& text) {
  auto set = make_ref_counted<WasSet>();
  side.connection->SetRemoteDescription(CreateSessionDescription(type, text),
                                        scoped_refptr<SetRemoteDescriptionObserverInterface>(set.get()));
  WaitFor(set->done, "remote description");
}

struct Program {
  explicit Program(bool has_devices, scoped_refptr<AudioProcessing> processing) {
    network->Start();
    worker->Start();
    signaling->Start();
    worker->BlockingCall([&] {
#ifdef _WIN32
      null9::OwnEchoRemoval own_echo_removal;
#endif
      devices = CreateAudioDeviceModule(
          environment, has_devices ? AudioDeviceModule::kPlatformDefaultAudio
                                   : AudioDeviceModule::kDummyAudio);
      if (devices == nullptr)
        Fail("no sound devices");
    });
    factory = CreatePeerConnectionFactory(
        network.get(), worker.get(), signaling.get(), devices,
        CreateBuiltinAudioEncoderFactory(), CreateBuiltinAudioDecoderFactory(),
        std::make_unique<VideoEncoderFactoryTemplate<LibvpxVp8EncoderTemplateAdapter>>(),
        std::make_unique<VideoDecoderFactoryTemplate<LibvpxVp8DecoderTemplateAdapter>>(), nullptr,
        processing);
  }
  void Connect(Side& side) {
    PeerConnectionInterface::RTCConfiguration configuration;
    configuration.sdp_semantics = SdpSemantics::kUnifiedPlan;
    auto made = factory->CreatePeerConnectionOrError(configuration,
                                                     PeerConnectionDependencies(&side));
    if (!made.ok())
      Fail(made.error().message());
    side.connection = made.MoveValue();
  }
  Environment environment = CreateEnvironment();
  std::unique_ptr<Thread> network = Thread::CreateWithSocketServer(),
                          worker = Thread::Create(), signaling = Thread::Create();
  scoped_refptr<AudioDeviceModule> devices;
  scoped_refptr<PeerConnectionFactoryInterface> factory;
};

}  // namespace

int main(int argc, char** argv) {
  for (int i = 1; i < argc; ++i) {
    const std::string text = argv[i];
    const size_t at = text.find('=');
    options[text.substr(0, at)] = at == std::string::npos ? "" : text.substr(at + 1);
  }
  const std::string out = Text("out", "trial");
  log_file = fopen((out + ".log").c_str(), "w");
#ifdef _WIN32
  WSADATA sockets;
  WSAStartup(MAKEWORD(2, 2), &sockets);
  // Otherwise 10 ms can take 16.
  timeBeginPeriod(1);
#endif
  InitializeSSL();

  auto builder = BuiltinAudioProcessingBuilder();
  builder.SetCapturePostProcessing(std::make_unique<Heard>(out + ".heard.raw"));
  auto removal = make_ref_counted<second_device::ToldEchoRemoval>(
      builder.Build(CreateEnvironment()));
  const std::string told = Text("told", "nothing");
  removal->set_told(told == "both"     ? Told::kBoth
                    : told == "second" ? Told::kSecondOnly
                                       : Told::kNothing);

  auto& sender = *new Program(false, nullptr);
  auto& listener = *new Program(true, removal);
  auto &there = *new Side, &here = *new Side;
  sender.Connect(there);
  listener.Connect(here);

  auto voice = make_ref_counted<SentSound>(Load(Text("voice", "")));
  auto stream = make_ref_counted<SentSound>(Load(Text("stream", "")));
  auto picture = make_ref_counted<SentPicture>();
  there.connection->AddTrack(sender.factory->CreateAudioTrack("voice", voice.get()), {"voice"});
  // One stream for both, so that WebRTC keeps them together.
  there.connection->AddTrack(sender.factory->CreateAudioTrack("sound", stream.get()), {"stream"});
  if (Has("picture"))
    there.connection->AddTrack(sender.factory->CreateVideoTrack(picture, "picture"), {"stream"});

  AudioOptions microphone;
  microphone.echo_cancellation = Text("removal", "on") == "on";
  microphone.highpass_filter = microphone.auto_gain_control =
      microphone.noise_suppression = Has("clean");
  here.connection->AddTrack(
      listener.factory->CreateAudioTrack(
          "microphone", listener.factory->CreateAudioSource(microphone).get()),
      {"microphone"});

  Take(here, SdpType::kOffer, Describe(there, SdpType::kOffer));
  Take(there, SdpType::kAnswer, Describe(here, SdpType::kAnswer));
  WaitFor(here.connected, "connection");

  second_device::SecondPlayer follows(Number("held", 40)), plain(Number("held", 40), false);
  std::vector<second_device::SecondPlayer*> players;
  std::atomic<bool> stop{false};
  std::vector<std::thread> threads;
  const auto play = [&](const char* name, second_device::SecondPlayer& player) {
    if (!Has(name))
      return;
    players.push_back(&player);
    threads.emplace_back([&, name] {
      if (!second_device::PlayOn(options[name], player, stop))
        Fail("the second device doesn't play");
    });
  };
  play("second", follows);
  play("plain", plain);
  // Only for one speaker that the microphone hears without a room between: a person who talks.
  second_device::SecondPlayer person(40);
  const std::vector<int16_t> words = Load(Text("person", ""));
  if (!words.empty()) {
    threads.emplace_back([&] {
      if (!second_device::PlayOn("", person, stop))
        Fail("the person can't be played");
    });
  }

  TakenStream taken(players, removal.get());
  SeenPicture seen;
  {
    std::lock_guard<std::mutex> lock(here.mutex);
    for (const auto& receiver : here.receivers) {
      if (receiver->track()->kind() == MediaStreamTrackInterface::kVideoKind) {
        static_cast<VideoTrackInterface*>(receiver->track().get())->AddOrUpdateSink(&seen, {});
      } else if (receiver->track()->id() == "sound" && !players.empty()) {
        auto* track = static_cast<AudioTrackInterface*>(receiver->track().get());
        track->AddSink(&taken);
        if (!Has("also-first"))
          track->GetSource()->SetVolume(0);
      }
    }
  }

  Log("begins", 0);
  const auto start = SteadyClock::now();
  const size_t blocks = static_cast<size_t>(Number("seconds", 20) * 100);
  for (size_t block = 0; block < blocks; ++block) {
    voice->Send(block);
    stream->Send(block);
    const size_t person_from = static_cast<size_t>(Number("person-from", 0) * 100);
    if (!words.empty() && block >= person_from)
      person.Push(&words[(block - person_from) * kPiece * 2 % words.size()], kPiece, Seconds());
    if (Has("picture") && block % 4 == 0)
      picture->Send(block % 500 < 20);
    if (block % 100 == 0 && Has("second")) {
      const auto state = follows.state();
      Log("held_ms", state.held_ms);
      Log("speed_ppm", (state.speed - 1) * 1e6);
      Log("gaps", state.gaps);
      Log("jumps", state.jumps);
    }
    if (block % 100 == 0 && Has("plain")) {
      const auto state = plain.state();
      Log("plain_held_ms", state.held_ms);
      Log("plain_gaps", state.gaps);
      Log("plain_jumps", state.jumps);
    }
    if (block % 100 == 0) {
      const auto numbers = removal->GetStatistics();
      Log("removal_delay_ms", numbers.delay_ms.value_or(-1));
    }
    // With a sign. Without one, being late by a hair would mean waiting for centuries.
    std::this_thread::sleep_until(start +
                                  std::chrono::milliseconds(10 * static_cast<int64_t>(block + 1)));
  }
  Log("ends", 0);
  stop = true;
  printf("done\n");
  fflush(stdout);
  std::_Exit(0);
}
