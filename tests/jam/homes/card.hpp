// The sound card, or a made-up one with a made-up cable for trying the program without any.
#pragma once

#include <atomic>
#include <chrono>
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <thread>
#include <vector>

#include "miniaudio.h"

using Moment = std::chrono::steady_clock::time_point;

// Called from the card's own threads. `play` fills left and right in turn. `hear` gets `inputs` samples
// for each moment.
struct Sounds {
  std::function<void(float *out, int count)> play;
  std::function<void(const float *in, int inputs, int count)> hear;
};

struct Way {
  bool alone = false;  // No other program can use the card meanwhile.
  int block = 0;       // Samples asked for.
};

class Card {
 public:
  virtual ~Card() = default;
  virtual int in_block() const = 0;   // Samples that the card hands over at once.
  virtual int out_block() const = 0;
  virtual int in_rate() const = 0;
  virtual int out_rate() const = 0;
};

struct Device {
  std::string name;
  ma_device_id id{};
};

class Devices {
 public:
  Devices();
  ~Devices();
  Devices(const Devices &) = delete;
  Devices &operator=(const Devices &) = delete;
  std::vector<Device> inputs() const { return list(true); }
  std::vector<Device> outputs() const { return list(false); }
  // Nothing if the card can't do it that way.
  std::unique_ptr<Card> open(const Device &in, const Device &out, Way way, Sounds sounds);

 private:
  ma_context context_{};
  std::vector<Device> list(bool capture) const;
};

// `cable` samples from the output to the input, on a clock that is `fast` times as fast as it should be.
std::unique_ptr<Card> made_up_card(int block, double fast, int cable, Sounds sounds);
