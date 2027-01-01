#include "stream_buffer.h"

#include <algorithm>
#include <new>
#include <utility>

namespace stream_buffer {

namespace {

// What a tiny picture takes besides its data, so that a flood of them counts too.
constexpr size_t kExtraBytes = 256;

// WebRTC shows nothing later than this. Anything else says nothing, such as a time of 0.
constexpr Duration kLongestUntilShown = std::chrono::seconds(10);

Limits Allowed(Limits limits) {
  return {std::clamp(limits.length, Duration::zero(), kLongest),
          std::min(limits.bytes, kMostBytes)};
}

size_t BytesOf(const Sound& sound) { return sound.samples.capacity() * sizeof(int16_t); }

// How long this much sound lasts.
Duration LengthOf(size_t samples, int rate, int channels) {
  return std::chrono::duration_cast<Duration>(
      std::chrono::microseconds(1'000'000 * static_cast<int64_t>(samples) / rate / channels));
}

Time EndOf(const Sound& sound) {
  return sound.came_at + LengthOf(sound.samples.size(), sound.rate, sound.channels);
}

}  // namespace

StreamBuffer::StreamBuffer(Limits limits)
    : limits_(Allowed(limits)), chance_(std::random_device{}()) {}

void StreamBuffer::AddPicture(Format format, bool is_key, int width, int height, int rotation,
                              Duration until_shown, const uint8_t* data, size_t size, Time now) {
  const std::lock_guard<std::mutex> lock(mutex_);
  if (is_stopped_) return;
  Trim(now);
  if (is_key) {
    needs_key_ = false;
    wait_ = kAskAgainAfter;
    const Duration later(
        std::uniform_int_distribution<Duration::rep>(0, kKeyFrameChance.count())(chance_));
    ask_at_ = now + kKeyFrameEvery + later;
  } else if (!needs_key_ && (groups_.empty() || groups_.back().pictures[0].format != format)) {
    needs_key_ = true;
  }
  if (data == nullptr || size == 0 || size > kLargestPicture) {
    // Those after it build on it.
    needs_key_ = true;
  }
  if (needs_key_) return;

  if (until_shown < -kLongestUntilShown || until_shown > kLongestUntilShown) {
    until_shown = Duration::zero();
  }
  last_shown_ = std::max(last_shown_, now + until_shown);
  try {
    Picture picture{format, is_key, width, height, rotation, now, last_shown_,
                    std::make_shared<const std::vector<uint8_t>>(data, data + size)};
    if (is_key) groups_.emplace_back();
    groups_.back().pictures.push_back(std::move(picture));
  } catch (const std::bad_alloc&) {
    Empty();
    return;
  }
  groups_.back().bytes += size + kExtraBytes;
  bytes_ += size + kExtraBytes;
  Trim(now);
}

void StreamBuffer::AddSound(const int16_t* samples, int rate, int channels, size_t length,
                            Time now) {
  const std::lock_guard<std::mutex> lock(mutex_);
  // WebRTC hands over 10 ms at a time.
  if (is_stopped_ || samples == nullptr || length == 0 || rate < 8000 || rate > 48000 ||
      channels < 1 || channels > 2 || length > static_cast<size_t>(rate) / 10) {
    return;
  }
  const size_t count = length * static_cast<size_t>(channels);
  const size_t second = static_cast<size_t>(rate) * static_cast<size_t>(channels);
  // Pieces come a bit unevenly. With more than this in between, some are missing.
  constexpr Duration kUneven = std::chrono::milliseconds(200);
  const bool goes_on = !sound_.empty() && sound_.back()->rate == rate &&
                       sound_.back()->channels == channels &&
                       sound_.back()->samples.size() + count <= second &&
                       now <= EndOf(*sound_.back()) + kUneven;
  try {
    if (!goes_on) {
      auto fresh = std::make_shared<Sound>(Sound{rate, channels, now, {}});
      fresh->samples.reserve(second);
      sound_.push_back(std::move(fresh));
      bytes_ += BytesOf(*sound_.back());
    }
    auto& last = sound_.back()->samples;
    last.insert(last.end(), samples, samples + count);
  } catch (const std::bad_alloc&) {
    Empty();
    return;
  }
  Trim(now);
}

bool StreamBuffer::WantsKeyFrame(Time now) {
  const std::lock_guard<std::mutex> lock(mutex_);
  if (is_stopped_) return false;
  Trim(now);
  if (needs_key_) {
    // Everything until the next one is lost, so this doesn't wait for the usual time.
    ask_at_ = std::min(ask_at_, now + wait_);
  }
  // Without a change since the last one, another would only be the same picture.
  const bool has_news = needs_key_ || groups_.empty() || groups_.back().pictures.size() > 1;
  if (!has_news || now < ask_at_) return false;
  ask_at_ = now + wait_;
  wait_ = std::min(2 * wait_, kLongestWait);
  return true;
}

Kept StreamBuffer::Copy(Time now) {
  const std::lock_guard<std::mutex> lock(mutex_);
  Trim(now);
  Kept kept;
  for (const Group& group : groups_) {
    kept.pictures.insert(kept.pictures.end(), group.pictures.begin(), group.pictures.end());
  }
  kept.sound.assign(sound_.begin(), sound_.end());
  if (!sound_.empty()) kept.sound.back() = std::make_shared<const Sound>(*sound_.back());
  return kept;
}

void StreamBuffer::Clear() {
  const std::lock_guard<std::mutex> lock(mutex_);
  Empty();
}

void StreamBuffer::Stop() {
  const std::lock_guard<std::mutex> lock(mutex_);
  is_stopped_ = true;
  Empty();
}

size_t StreamBuffer::bytes() const {
  const std::lock_guard<std::mutex> lock(mutex_);
  return bytes_;
}

void StreamBuffer::Empty() {
  groups_.clear();
  sound_.clear();
  bytes_ = 0;
  needs_key_ = true;
}

void StreamBuffer::DropOldestGroup() {
  bytes_ -= groups_.front().bytes;
  groups_.pop_front();
  if (groups_.empty()) needs_key_ = true;
}

void StreamBuffer::DropOldestSound() {
  bytes_ -= BytesOf(*sound_.front());
  sound_.pop_front();
}

void StreamBuffer::Trim(Time now) {
  const Time wanted = now - limits_.length;
  const auto start = [](const Group& group) { return group.pictures[0].came_at; };
  while (!groups_.empty() && ((groups_.size() > 1 && start(groups_[1]) <= wanted) ||
                              start(groups_[0]) < wanted - kLongestExtra)) {
    DropOldestGroup();
  }
  while (bytes_ > limits_.bytes && !groups_.empty()) DropOldestGroup();
  // No sound from before the pictures, but it can be there without any.
  const Time first = groups_.empty() ? wanted : start(groups_[0]);
  while (!sound_.empty() && (EndOf(*sound_.front()) < first || bytes_ > limits_.bytes)) {
    DropOldestSound();
  }
}

}  // namespace stream_buffer
