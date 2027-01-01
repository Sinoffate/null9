// What happens to the sound: what the card hears goes out, what the other side sends is played, and
// short test sounds measure how long that takes.
#pragma once

#include <array>
#include <atomic>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <functional>
#include <numbers>
#include <optional>
#include <semaphore>
#include <thread>
#include <vector>

#include "player.hpp"

inline double seconds() {
  return std::chrono::duration<double>(std::chrono::steady_clock::now().time_since_epoch()).count();
}

inline void put32(uint8_t *to, uint32_t value) { for (int i = 0; i < 4; i++) to[i] = static_cast<uint8_t>(value >> (8 * i)); }
inline uint32_t get32(const uint8_t *from) {
  uint32_t value = 0;
  for (int i = 0; i < 4; i++) value |= static_cast<uint32_t>(from[i]) << (8 * i);
  return value;
}

// Counts times in steps of 0.1 ms, up to half a second.
class Times {
 public:
  void add(double s) { counts_[static_cast<size_t>(std::clamp(s * 1e4, 0.0, static_cast<double>(counts_.size() - 1)))]++; }
  // In milliseconds. `part` of all times are at most this long.
  std::optional<double> at(double part) const {
    int64_t all = 0;
    for (const auto &c : counts_) all += c;
    if (!all) return {};
    int64_t seen = 0;
    for (size_t i = 0; i < counts_.size(); i++)
      if ((seen += counts_[i]) >= part * static_cast<double>(all)) return static_cast<double>(i) / 10;
    return {};
  }

 private:
  std::array<std::atomic<int64_t>, 5000> counts_{};
};

// A 10 ms chirp that is easy to find again.
inline std::vector<float> test_sound() {
  std::vector<float> sound(480);
  for (size_t i = 0; i < sound.size(); i++) {
    const double t = static_cast<double>(i) / RATE, whole = static_cast<double>(sound.size()) / RATE;
    const double window = 0.5 - 0.5 * std::cos(2 * std::numbers::pi * t / whole);
    sound[i] = static_cast<float>(0.25 * window * std::sin(2 * std::numbers::pi * (1000 * t + 5000 / whole * t * t / 2)));
  }
  return sound;
}

// Where in `heard` the test sound begins. Nothing if it isn't there.
inline std::optional<int> find(const std::vector<float> &heard, const std::vector<float> &sound) {
  double own = 0;
  for (float s : sound) own += s * s;
  double best = 0;
  int where = 0;
  for (size_t at = 0; at + sound.size() <= heard.size(); at++) {
    double both = 0, power = 1e-9;
    for (size_t i = 0; i < sound.size(); i++) {
      both += heard[at + i] * sound[i];
      power += heard[at + i] * heard[at + i];
    }
    const double like = std::abs(both) / std::sqrt(power * own);  // Some cards turn the sound upside down.
    if (like > best) { best = like; where = static_cast<int>(at); }
  }
  if (best < 0.6) return {};
  return where;
}

class Jam {
 public:
  enum class Mode { play, own_test, far_test, mirror };
  static constexpr size_t PACKET = 12 + PACKED;  // Number, the last number heard, how long ago, and sound.
  static constexpr int TESTS = 8, LISTEN = RATE / 2;

  Player player;
  Times pings;
  std::atomic<bool> sending{false};       // Whether the other side hears our input.
  std::atomic<int> level{0};              // 0 to 100, from the person.
  std::atomic<int> input{0};              // 0 is the first two together as left and right, 1 and up is a single one.
  std::atomic<int> inputs{0};             // How many the card has.
  std::atomic<Mode> mode{Mode::play};
  std::atomic<int64_t> plays{0}, hears{0};  // Samples so far.
  std::atomic<int> stumbles{0};           // Times that the machine was too slow for its own sound card.
  std::atomic<float> loudest{0};          // Of our own input since it was last asked for.

  explicit Jam(std::function<void(const uint8_t *, size_t)> send) : send_(std::move(send)), sound_(test_sound()) {
    int error = 0;
    encoder_ = opus_encoder_create(RATE, 2, OPUS_APPLICATION_RESTRICTED_LOWDELAY, &error);
    if (error) std::abort();
    opus_encoder_ctl(encoder_, OPUS_SET_BITRATE(PACKED * 8 * RATE / FRAME));
    opus_encoder_ctl(encoder_, OPUS_SET_VBR(0));  // Sizes that change would tell what is played.
    sender_ = std::thread([this] { run(); });
  }
  ~Jam() {
    stop_ = true;
    more_.release();
    sender_.join();
    opus_encoder_destroy(encoder_);
  }
  Jam(const Jam &) = delete;
  Jam &operator=(const Jam &) = delete;

  void connected() { connected_ = true; }

  // From the network.
  void got(const uint8_t *data, size_t size) {
    if (size != PACKET) return;
    const double now = seconds();
    const uint32_t number = get32(data), echo = get32(data + 4), held = get32(data + 8);
    // `sent_` holds the last few seconds, and 0xffffffff says that nothing was heard yet.
    if (echo != UINT32_MAX && echo < number_ && number_ - echo < sent_.size()) {
      const double ping = now - sent_[echo % sent_.size()] - held / 1e6;
      if (ping > 0 && ping < 5) pings.add(ping);
    }
    player.got(number, data + 12);
    heard_at_ = now;
    heard_ = number;
  }

  // From the sound card, on its own threads.
  void play(float *out, int count) {
    watch(play_due_, count);
    const Mode now = mode;
    player.pull(out, count);
    if (now == Mode::own_test || now == Mode::far_test) {
      if (wanted_.exchange(false)) {
        next_ = 0;
        collected_ = 0;
        began_ = seconds();
        collecting_ = true;
      }
      if (now == Mode::far_test) collect(out, 2, 0, count);  // From the same moment on that the test sound goes out.
      std::fill_n(out, count * 2, 0.f);
      for (int i = 0; i < count && next_ < sound_.size(); i++, next_++) out[i * 2] = out[i * 2 + 1] = sound_[next_];
    } else {
      // Up slowly and never above what the person set. A partner can't make it louder than that.
      const auto part = static_cast<float>(level) / 100;
      const float goal = now == Mode::mirror ? 1 : part * part;
      if (now != mode_before_) gain_ = 0;
      for (int i = 0; i < count; i++) {
        gain_ = goal < gain_ ? goal : gain_ + std::min(goal - gain_, 1.f / RATE);
        for (int side = 0; side < 2; side++) {
          float &s = out[i * 2 + side];
          s = std::isfinite(s) ? std::clamp(s, -1.f, 1.f) * gain_ : 0;
        }
      }
    }
    mode_before_ = now;
    plays += count;
  }
  void hear(const float *in, int channels, int count) {
    watch(hear_due_, count);
    inputs = channels;
    if (mode == Mode::own_test) {
      if (collecting_ && collected_ == 0) first_heard_ = seconds() - began_;
      collect(in, channels, chosen(channels).first, count);
    }
    const auto [left, right] = chosen(channels);
    const int64_t at = hears;
    float most = 0;
    for (int i = 0; i < count; i++) {
      const auto place = static_cast<size_t>((at + i) % RATE) * 2;
      ring_[place] = in[i * channels + left];
      ring_[place + 1] = in[i * channels + right];
      most = std::max({most, std::abs(ring_[place]), std::abs(ring_[place + 1])});
    }
    if (most > loudest) loudest = most;
    hears = at + count;
    more_.release();
  }

  // The time in milliseconds from our output back to us: through the cable alone in `own_test`,
  // and through both cables and twice the way in `far_test`. Takes a few seconds.
  std::optional<double> measure(Mode which) {
    mode = which;
    std::vector<double> times;
    for (int i = 0; i < TESTS; i++) {
      // An uneven rhythm, so that a block or packet doesn't always meet the same moment.
      std::this_thread::sleep_for(std::chrono::microseconds(250000 + i * 1137));
      collecting_ = false;
      wanted_ = true;
      for (int k = 0; k < 200 && !(collecting_ && collected_ >= LISTEN); k++) std::this_thread::sleep_for(std::chrono::milliseconds(10));
      if (!(collecting_ && collected_ >= LISTEN)) continue;
      collecting_ = false;
      if (const auto at = find(tested_, sound_)) times.push_back(*at * 1000.0 / RATE + (which == Mode::own_test ? first_heard_ * 1000 : 0));
    }
    if (times.size() < TESTS / 2) return {};
    std::sort(times.begin(), times.end());
    return times[times.size() / 2];
  }

 private:
  std::function<void(const uint8_t *, size_t)> send_;
  const std::vector<float> sound_;
  OpusEncoder *encoder_ = nullptr;
  std::vector<float> ring_ = std::vector<float>(RATE * 2);  // One second of our own input.
  std::counting_semaphore<> more_{0};
  std::atomic<bool> stop_{false}, connected_{false};
  std::thread sender_;
  std::array<std::atomic<double>, 2048> sent_{};
  std::atomic<uint32_t> number_{0}, heard_{UINT32_MAX};
  std::atomic<double> heard_at_{0};
  double play_due_ = 0, hear_due_ = 0;
  float gain_ = 0;
  Mode mode_before_ = Mode::play;
  // The test sound that is on its way.
  std::vector<float> tested_ = std::vector<float>(LISTEN);
  std::atomic<bool> wanted_{false}, collecting_{false};
  std::atomic<int> collected_{0};
  std::atomic<double> began_{0}, first_heard_{0};
  size_t next_ = SIZE_MAX;

  std::pair<int, int> chosen(int channels) const {
    const int one = input;
    if (one > 0 && one <= channels) return {one - 1, one - 1};
    return {0, channels > 1 ? 1 : 0};
  }
  void collect(const float *from, int channels, int channel, int count) {
    if (!collecting_) return;
    int have = collected_;
    for (int i = 0; i < count && have < LISTEN; i++) tested_[static_cast<size_t>(have++)] = from[i * channels + channel];
    collected_ = have;
  }
  // More than 20 ms behind means that sound was lost.
  void watch(double &due, int count) {
    const double now = seconds();
    if (due > 0 && now > due + 0.02) stumbles++;
    due = now + static_cast<double>(count) / RATE;
  }

  void run() {
    int64_t taken = 0;
    std::array<float, FRAME * 2> frame;
    std::array<uint8_t, PACKET> packet;
    while (!stop_) {
      more_.acquire();
      if (hears - taken > RATE / 2) taken = hears - FRAME;  // We stood still, and this is old.
      while (hears - taken >= FRAME) {
        const bool open = mode == Mode::far_test || mode == Mode::mirror || (mode == Mode::play && sending);
        for (size_t i = 0; i < frame.size(); i++) {
          const float s = ring_[static_cast<size_t>((taken + static_cast<int64_t>(i / 2)) % RATE) * 2 + i % 2];
          frame[i] = open && std::isfinite(s) ? std::clamp(s, -1.f, 1.f) : 0;
        }
        taken += FRAME;
        if (opus_encode_float(encoder_, frame.data(), FRAME, packet.data() + 12, PACKED) != PACKED || !connected_) continue;
        const uint32_t number = number_, heard = heard_;
        const double now = seconds();
        put32(packet.data(), number);
        put32(packet.data() + 4, heard);
        put32(packet.data() + 8, heard == UINT32_MAX ? 0 : static_cast<uint32_t>(std::clamp((now - heard_at_) * 1e6, 0.0, 4e9)));
        sent_[number % sent_.size()] = now;
        number_ = number + 1;
        send_(packet.data(), packet.size());
      }
    }
  }
};
