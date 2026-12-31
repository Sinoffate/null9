// Tells WebRTC's echo removal about sound that another device plays.
//
// WebRTC mixes what it plays, shows the mix to its echo removal, and gives it to one device.
// This stands between the two. It shows the echo removal the mix together with the sound for
// the second device, and leaves the mix for the first device as it was.
//
// In the app this would be a patch to app/native/webrtc: RTCAudioProcessingImpl hands out its
// AudioProcessing, and would hand out this one around it. WebRTC itself stays as it is.
#pragma once

#include <algorithm>
#include <array>
#include <cstdint>
#include <memory>
#include <mutex>
#include <utility>
#include <vector>

#include "api/audio/audio_processing.h"
#include "common_audio/resampler/include/push_resampler.h"
#include "modules/audio_processing/include/aec_dump.h"

namespace second_device {

constexpr int kRate = 48000;
constexpr size_t kPiece = kRate / 100;

// What the echo removal hears of.
enum class Told {
  kNothing,  // Only the first device, as in the app today.
  kBoth,
  kSecondOnly,
};

class ToldEchoRemoval : public webrtc::AudioProcessing {
 public:
  explicit ToldEchoRemoval(webrtc::scoped_refptr<webrtc::AudioProcessing> inner)
      : inner_(std::move(inner)) {}

  void set_told(Told told) { told_ = told; }

  // Takes 10 ms in two channels at 48 kHz, on the thread that plays, and before the mix that
  // they belong to. That holds for an AudioTrackSink of a received track: the mixer calls it.
  void AddSecond(const int16_t* samples) {
    for (size_t i = 0; i < second_.size(); ++i)
      second_[i] = static_cast<int16_t>(
          std::clamp<int>(second_[i] + samples[i], INT16_MIN, INT16_MAX));
    has_second_ = true;
  }

  int ProcessReverseStream(const int16_t* const src,
                           const webrtc::StreamConfig& in,
                           const webrtc::StreamConfig& out,
                           int16_t* const dest) override {
    if (told_ == Told::kNothing || !has_second_) {
      Forget();
      if (told_ == Told::kSecondOnly) {
        shown_.assign(in.num_samples(), 0);
        return Show(src, in, out, dest);
      }
      return inner_->ProcessReverseStream(src, in, out, dest);
    }
    // The mix can come at another rate, and with one channel.
    const size_t frames = in.num_frames();
    const size_t channels = in.num_channels();
    resampled_.resize(frames * 2);
    resampler_.Resample(
        webrtc::InterleavedView<const int16_t>(second_.data(), kPiece, 2),
        webrtc::InterleavedView<int16_t>(resampled_.data(), frames, 2));
    Forget();
    shown_.resize(frames * channels);
    for (size_t i = 0; i < frames; ++i) {
      const int left = resampled_[2 * i], right = resampled_[2 * i + 1];
      for (size_t c = 0; c < channels; ++c) {
        const int first =
            told_ == Told::kSecondOnly ? 0 : src[i * channels + c];
        const int second = channels == 1 ? (left + right) / 2
                                         : (c == 0 ? left : right);
        shown_[i * channels + c] = static_cast<int16_t>(
            std::clamp<int>(first + second, INT16_MIN, INT16_MAX));
      }
    }
    return Show(src, in, out, dest);
  }

  // Everything below only passes on.
  int Initialize() override { return inner_->Initialize(); }
  int Initialize(const webrtc::ProcessingConfig& c) override {
    return inner_->Initialize(c);
  }
  void ApplyConfig(const Config& c) override { inner_->ApplyConfig(c); }
  int proc_sample_rate_hz() const override {
    return inner_->proc_sample_rate_hz();
  }
  int proc_split_sample_rate_hz() const override {
    return inner_->proc_split_sample_rate_hz();
  }
  size_t num_input_channels() const override {
    return inner_->num_input_channels();
  }
  size_t num_proc_channels() const override {
    return inner_->num_proc_channels();
  }
  size_t num_output_channels() const override {
    return inner_->num_output_channels();
  }
  size_t num_reverse_channels() const override {
    return inner_->num_reverse_channels();
  }
  void set_output_will_be_muted(bool muted) override {
    inner_->set_output_will_be_muted(muted);
  }
  bool get_output_will_be_muted() override {
    return inner_->get_output_will_be_muted();
  }
  void SetRuntimeSetting(RuntimeSetting s) override {
    inner_->SetRuntimeSetting(s);
  }
  bool PostRuntimeSetting(RuntimeSetting s) override {
    return inner_->PostRuntimeSetting(s);
  }
  int ProcessStream(const int16_t* const src,
                    const webrtc::StreamConfig& in,
                    const webrtc::StreamConfig& out,
                    int16_t* const dest) override {
    return inner_->ProcessStream(src, in, out, dest);
  }
  int ProcessStream(const float* const* src,
                    const webrtc::StreamConfig& in,
                    const webrtc::StreamConfig& out,
                    float* const* dest) override {
    return inner_->ProcessStream(src, in, out, dest);
  }
  int ProcessReverseStream(const float* const* src,
                           const webrtc::StreamConfig& in,
                           const webrtc::StreamConfig& out,
                           float* const* dest) override {
    return inner_->ProcessReverseStream(src, in, out, dest);
  }
  int AnalyzeReverseStream(const float* const* data,
                           const webrtc::StreamConfig& c) override {
    return inner_->AnalyzeReverseStream(data, c);
  }
  bool GetLinearAecOutput(
      std::span<std::array<float, 160>> linear) const override {
    return inner_->GetLinearAecOutput(linear);
  }
  void set_stream_analog_level(int level) override {
    inner_->set_stream_analog_level(level);
  }
  int recommended_stream_analog_level() const override {
    return inner_->recommended_stream_analog_level();
  }
  int set_stream_delay_ms(int delay) override {
    return inner_->set_stream_delay_ms(delay);
  }
  int stream_delay_ms() const override { return inner_->stream_delay_ms(); }
  void set_stream_key_pressed(bool pressed) override {
    inner_->set_stream_key_pressed(pressed);
  }
  bool CreateAndAttachAecDump(absl::string_view name,
                              int64_t max,
                              webrtc::TaskQueueBase* queue) override {
    return inner_->CreateAndAttachAecDump(name, max, queue);
  }
  bool CreateAndAttachAecDump(FILE* file,
                              int64_t max,
                              webrtc::TaskQueueBase* queue) override {
    return inner_->CreateAndAttachAecDump(file, max, queue);
  }
  void AttachAecDump(std::unique_ptr<webrtc::AecDump> dump) override {
    inner_->AttachAecDump(std::move(dump));
  }
  void DetachAecDump() override { inner_->DetachAecDump(); }
  webrtc::AudioProcessingStats GetStatistics() override {
    return inner_->GetStatistics();
  }
  webrtc::AudioProcessingStats GetStatistics(bool has_remote) override {
    return inner_->GetStatistics(has_remote);
  }
  Config GetConfig() const override { return inner_->GetConfig(); }

 private:
  void Forget() {
    second_.fill(0);
    has_second_ = false;
  }

  // The answer goes nowhere, so that the first device plays only its own sound. The app does
  // nothing else to the played sound in there.
  int Show(const int16_t* src,
           const webrtc::StreamConfig& in,
           const webrtc::StreamConfig& out,
           int16_t* dest) {
    if (dest != src && in.num_samples() == out.num_samples())
      std::copy_n(src, in.num_samples(), dest);
    unheard_.resize(out.num_samples());
    return inner_->ProcessReverseStream(shown_.data(), in, out,
                                        unheard_.data());
  }

  const webrtc::scoped_refptr<webrtc::AudioProcessing> inner_;
  Told told_ = Told::kNothing;
  bool has_second_ = false;
  std::array<int16_t, kPiece * 2> second_{};
  webrtc::PushResampler<int16_t> resampler_;
  std::vector<int16_t> resampled_, shown_, unheard_;
};

}  // namespace second_device
