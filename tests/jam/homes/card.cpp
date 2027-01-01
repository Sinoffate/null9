#define MINIAUDIO_IMPLEMENTATION
#define MA_NO_DECODING
#define MA_NO_ENCODING
#define MA_NO_ENGINE
#define MA_NO_NODE_GRAPH
#define MA_NO_RESOURCE_MANAGER
#define MA_NO_GENERATION
#include "card.hpp"

#include <algorithm>
#include <stdexcept>

#include "player.hpp"

Devices::Devices() {
#ifdef _WIN32
  const std::vector<ma_backend> kinds{ma_backend_wasapi};
#else
  const std::vector<ma_backend> kinds{ma_backend_alsa};
#endif
  ma_context_config config = ma_context_config_init();
  config.threadPriority = ma_thread_priority_realtime;
  if (ma_context_init(kinds.data(), static_cast<ma_uint32>(kinds.size()), &config, &context_) != MA_SUCCESS)
    throw std::runtime_error("This system has no sound that the program can use.");
}

Devices::~Devices() { ma_context_uninit(&context_); }

std::vector<Device> Devices::list(bool capture) const {
  ma_device_info *out = nullptr, *in = nullptr;
  ma_uint32 outs = 0, ins = 0;
  std::vector<Device> found;
  if (ma_context_get_devices(const_cast<ma_context *>(&context_), &out, &outs, &in, &ins) != MA_SUCCESS) return found;
  const ma_device_info *from = capture ? in : out;
  for (ma_uint32 i = 0; i < (capture ? ins : outs); i++)
    if (std::string(from[i].name).find("Discard all samples") == std::string::npos) found.push_back({from[i].name, from[i].id});  // ALSA's null.
  return found;
}

namespace {

// Input and output are opened one by one. Together, miniaudio would put another buffer in between.
class RealCard : public Card {
 public:
  RealCard(ma_context &context, const Device &in, const Device &out, Way way, Sounds sounds) : sounds_(std::move(sounds)) {
    for (const bool capture : {true, false}) {
      ma_device_config config = ma_device_config_init(capture ? ma_device_type_capture : ma_device_type_playback);
      config.sampleRate = RATE;
      config.periodSizeInFrames = static_cast<ma_uint32>(way.block);
      config.periods = 2;
#ifdef _WIN32
      // Windows itself keeps two of these buffers when a program has the card alone.
      if (way.alone) config.periods = 1;
#endif
      config.performanceProfile = ma_performance_profile_low_latency;
      config.noFixedSizedCallback = MA_TRUE;
      config.noClip = MA_TRUE;
      config.pUserData = this;
      config.dataCallback = called;
      config.wasapi.usage = ma_wasapi_usage_pro_audio;
      config.wasapi.noAutoConvertSRC = MA_TRUE;  // Windows only gives short blocks at the card's own rate.
      config.wasapi.noAutoStreamRouting = MA_TRUE;
      const ma_share_mode share = way.alone ? ma_share_mode_exclusive : ma_share_mode_shared;
      if (capture) {
        config.capture.pDeviceID = &in.id;
        config.capture.format = ma_format_f32;
        config.capture.channels = 0;  // All that it has, because the person picks one.
        config.capture.shareMode = share;
      } else {
        config.playback.pDeviceID = &out.id;
        config.playback.format = ma_format_f32;
        config.playback.channels = 2;
        config.playback.shareMode = share;
      }
      ma_device &device = capture ? in_ : out_;
      if (ma_device_init(&context, &config, &device) != MA_SUCCESS) { close(); throw std::runtime_error("no"); }
      (capture ? in_open_ : out_open_) = true;
    }
    if (ma_device_start(&in_) != MA_SUCCESS || ma_device_start(&out_) != MA_SUCCESS) { close(); throw std::runtime_error("no"); }
  }
  ~RealCard() override { close(); }
  int in_block() const override { return static_cast<int>(in_.capture.internalPeriodSizeInFrames); }
  int out_block() const override { return static_cast<int>(out_.playback.internalPeriodSizeInFrames); }
  int in_rate() const override { return static_cast<int>(in_.capture.internalSampleRate); }
  int out_rate() const override { return static_cast<int>(out_.playback.internalSampleRate); }

 private:
  Sounds sounds_;
  ma_device in_{}, out_{};
  bool in_open_ = false, out_open_ = false;

  void close() {
    if (in_open_) ma_device_uninit(&in_);
    if (out_open_) ma_device_uninit(&out_);
    in_open_ = out_open_ = false;
  }
  static void called(ma_device *device, void *out, const void *in, ma_uint32 count) {
    auto &me = *static_cast<RealCard *>(device->pUserData);
    if (out) me.sounds_.play(static_cast<float *>(out), static_cast<int>(count));
    if (in) me.sounds_.hear(static_cast<const float *>(in), static_cast<int>(device->capture.channels), static_cast<int>(count));
  }
};

class MadeUpCard : public Card {
 public:
  MadeUpCard(int block, double fast, int cable, Sounds sounds)
      : block_(block), sounds_(std::move(sounds)), wire_(static_cast<size_t>(cable) * 2), thread_([this, fast] { run(fast); }) {}
  ~MadeUpCard() override {
    stop_ = true;
    thread_.join();
  }
  int in_block() const override { return block_; }
  int out_block() const override { return block_; }
  int in_rate() const override { return RATE; }
  int out_rate() const override { return RATE; }

 private:
  int block_;
  Sounds sounds_;
  std::vector<float> wire_;
  std::atomic<bool> stop_{false};
  std::thread thread_;

  void run(double fast) {
    std::vector<float> now(static_cast<size_t>(block_) * 2);
    const auto start = std::chrono::steady_clock::now();
    for (int64_t blocks = 1; !stop_; blocks++) {
      const auto due = start + std::chrono::nanoseconds(static_cast<int64_t>(static_cast<double>(blocks * block_) * 1e9 / RATE / fast));
      // Windows may wake a program 2 ms late, so the last bit is waited for awake.
      std::this_thread::sleep_until(due - std::chrono::milliseconds(2));
      while (std::chrono::steady_clock::now() < due) std::this_thread::yield();
      sounds_.play(now.data(), block_);
      wire_.insert(wire_.end(), now.begin(), now.end());
      std::copy_n(wire_.begin(), now.size(), now.begin());
      wire_.erase(wire_.begin(), wire_.begin() + static_cast<std::ptrdiff_t>(now.size()));
      sounds_.hear(now.data(), 2, block_);
    }
  }
};

}  // namespace

std::unique_ptr<Card> Devices::open(const Device &in, const Device &out, Way way, Sounds sounds) {
  try {
    return std::make_unique<RealCard>(context_, in, out, way, std::move(sounds));
  } catch (const std::runtime_error &) {
    return nullptr;
  }
}

std::unique_ptr<Card> made_up_card(int block, double fast, int cable, Sounds sounds) {
  return std::make_unique<MadeUpCard>(block, fast, cable, std::move(sounds));
}
