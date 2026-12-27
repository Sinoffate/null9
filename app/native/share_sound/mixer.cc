#include "mixer.h"

#ifdef _WIN32
#include <windows.h>

#include <timeapi.h>
#endif

#include <algorithm>
#include <array>
#include <chrono>

namespace share_sound {

namespace {

// All in samples of each channel.
constexpr size_t kMore = 2 * kPiece;
constexpr size_t kMostWanted = 16 * kPiece;
// How much more than wanted may wait, before the oldest is dropped.
constexpr size_t kSpare = 6 * kPiece;

// If sound comes back within this many pieces, it was late. Otherwise the program was
// silent for a while.
constexpr int kLate = 20;

}  // namespace

void Queue::Push(const int16_t* samples, size_t length) {
  samples_.erase(samples_.begin(), samples_.begin() + start_);
  start_ = 0;
  samples_.insert(samples_.end(), samples, samples + length * kChannels);
  if (size() > wanted_ + kSpare)
    Drop(size() - wanted_);
}

void Queue::Pull(int32_t* sum) {
  if (is_waiting_) {
    if (size() < wanted_) {
      // The end of the last sound is of no use before the next one.
      if (++waits_ > kLate)
        Drop(size());
      return;
    }
    if (has_run_out_ && waits_ <= kLate)
      wanted_ = std::min(wanted_ + kMore, kMostWanted);
    is_waiting_ = false;
  }
  const size_t length = std::min(size(), kPiece);
  for (size_t i = 0; i < length * kChannels; i++)
    sum[i] += samples_[start_ + i];
  Drop(length);
  if (length < kPiece) {
    is_waiting_ = has_run_out_ = true;
    waits_ = 0;
  }
}

void Queue::Drop(size_t length) {
  start_ += length * kChannels;
}

Mixer::Mixer(Take take) : take_(std::move(take)) {
  thread_ = std::thread([this] { Run(); });
}

Mixer::~Mixer() {
  is_stopping_ = true;
  thread_.join();
}

void Mixer::Push(uint32_t program, const int16_t* samples, size_t length) {
  std::lock_guard<std::mutex> lock(mutex_);
  queues_[program].Push(samples, length);
}

void Mixer::Remove(uint32_t program) {
  std::lock_guard<std::mutex> lock(mutex_);
  queues_.erase(program);
}

void Mixer::Run() {
  using Clock = std::chrono::steady_clock;
  constexpr auto kTime = std::chrono::milliseconds(10);
#ifdef _WIN32
  // Otherwise Windows wakes this up only every 16 ms.
  timeBeginPeriod(1);
#endif
  auto due = Clock::now();
  while (!is_stopping_) {
    std::array<int32_t, kPiece * kChannels> sum{};
    {
      std::lock_guard<std::mutex> lock(mutex_);
      for (auto& queue : queues_)
        queue.second.Pull(sum.data());
    }
    std::array<int16_t, kPiece * kChannels> piece;
    std::transform(sum.begin(), sum.end(), piece.begin(), [](int32_t sample) {
      return static_cast<int16_t>(std::clamp(sample, -32768, 32767));
    });
    take_(piece.data());
    due += kTime;
    // After this computer slept, don't rush to catch up.
    if (Clock::now() - due > 10 * kTime)
      due = Clock::now();
    std::this_thread::sleep_until(due);
  }
#ifdef _WIN32
  timeEndPeriod(1);
#endif
}

}  // namespace share_sound
