#include "second_device.h"

#include <chrono>
#include <thread>

#include "output.h"

namespace second_device {

namespace {

double Now() {
  return std::chrono::duration<double>(
             std::chrono::steady_clock::now().time_since_epoch())
      .count();
}

}  // namespace

SecondDevice::SecondDevice() : sum_([this](const int16_t* piece) { Take(piece); }) {}

SecondDevice::~SecondDevice() {
  Use("");
}

void SecondDevice::Use(const std::string& id) {
  std::shared_ptr<Playing> next;
  if (!id.empty()) {
    next = std::make_shared<Playing>();
    // Nobody waits for it, because a system's sound can hang.
    std::thread(Run, next, id).detach();
  }
  std::lock_guard<std::mutex> lock(mutex_);
  if (playing_)
    playing_->is_stopped = true;
  playing_ = std::move(next);
}

void SecondDevice::Add(uint64_t source, const int16_t* piece) {
  sum_.Add(source, piece);
}

void SecondDevice::Take(const int16_t* piece) {
  std::shared_ptr<Playing> playing;
  {
    std::lock_guard<std::mutex> lock(mutex_);
    playing = playing_;
  }
  if (playing && playing->status == Status::kPlaying)
    playing->player.Push(piece, kPiece, Now());
}

State SecondDevice::state() {
  std::lock_guard<std::mutex> lock(mutex_);
  if (!playing_)
    return {Status::kOff, 0, 0};
  const auto player = playing_->player.state();
  const double late = playing_->late_ms;
  const Status status =
      playing_->standstill.Look(Now(), playing_->taken) ? Status::kFailed : playing_->status.load();
  return {status, late == 0 ? 0 : late + player.held_ms, player.gaps};
}

void SecondDevice::Run(const std::shared_ptr<Playing>& playing, const std::string& id) {
  const std::unique_ptr<Output> output(Open(id));
  if (!output) {
    playing->status = Status::kFailed;
    return;
  }
  playing->status = Status::kPlaying;
  const auto fill = [&playing](int16_t* out, size_t frames) {
    playing->player.Pull(out, frames, Now());
    playing->taken = playing->taken + static_cast<double>(frames);
  };
  for (int i = 0; !playing->is_stopped; ++i) {
    if (!output->Play(fill)) {
      playing->status = Status::kFailed;
      return;
    }
    // Asking takes a moment, and it hardly changes.
    if (i % 100 == 50)
      playing->late_ms = output->LateMs();
  }
}

}  // namespace second_device
