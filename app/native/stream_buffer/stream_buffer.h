// Keeps the last seconds of one stream in memory, as it came: encoded pictures, and sound.
// README.md says what for. It looks inside no picture, and writes and logs nothing.
#pragma once

#include <chrono>
#include <cstddef>
#include <cstdint>
#include <deque>
#include <memory>
#include <mutex>
#include <random>
#include <vector>

namespace stream_buffer {

using Clock = std::chrono::steady_clock;
using Time = Clock::time_point;
using Duration = Clock::duration;

enum class Format { kVp8, kH264, kH265, kAv1 };

struct Picture {
  Format format = Format::kVp8;
  bool is_key = false;
  // 0 where only the picture itself says it. Can still be the old size on the key frame
  // right after a change, so to be sure, read it from the picture.
  int width = 0;
  int height = 0;
  // How far to turn it clockwise to show it, in degrees.
  int rotation = 0;
  Time came_at;
  // Never before the picture in front of it.
  Time shown_at;
  std::shared_ptr<const std::vector<uint8_t>> data;
};

// Up to a second of sound without a gap.
struct Sound {
  int rate = 0;
  int channels = 0;
  // When its first sample came. The media library hands sound over just before it is heard.
  Time came_at;
  std::vector<int16_t> samples;
};

// What was there at one moment. Each picture can be decoded after those in front of it.
struct Kept {
  std::vector<Picture> pictures;
  std::vector<std::shared_ptr<const Sound>> sound;
};

struct Limits {
  Duration length;
  size_t bytes = 0;
};

// Nobody can ask for more than this.
constexpr Duration kLongest = std::chrono::minutes(2);
constexpr size_t kMostBytes = size_t{512} << 20;

constexpr size_t kLargestPicture = size_t{16} << 20;

// Pictures go in groups, because only a key frame can be decoded by itself. So the oldest
// can be older than asked for, but never by more than this.
constexpr Duration kLongestExtra = std::chrono::seconds(10);

// How old the last key frame gets before we want another, and up to how much later by
// chance. One reaches every viewer, so whoever is first asks for all of them.
constexpr Duration kKeyFrameEvery = std::chrono::seconds(5);
constexpr Duration kKeyFrameChance = std::chrono::seconds(1);

// The wait for an answer before asking again. It doubles each time, up to the longest.
constexpr Duration kAskAgainAfter = std::chrono::seconds(2);
constexpr Duration kLongestWait = std::chrono::seconds(32);

// All functions can be called on any thread. `now` must never go back.
class StreamBuffer {
 public:
  explicit StreamBuffer(Limits limits);
  StreamBuffer(const StreamBuffer&) = delete;
  StreamBuffer& operator=(const StreamBuffer&) = delete;

  // The next picture to decode, which is shown `until_shown` from now.
  void AddPicture(Format format, bool is_key, int width, int height, int rotation,
                  Duration until_shown, const uint8_t* data, size_t size, Time now);

  // The next piece of sound: `length` samples for each channel, in turns.
  void AddSound(const int16_t* samples, int rate, int channels, size_t length, Time now);

  // Whether to ask the sender for a key frame now. If so, this counts as having asked. Call
  // it about every second, which also lets go of what is too old when nothing new comes.
  bool WantsKeyFrame(Time now);

  // Copies hardly anything, so that the stream is not held up. So all of it stays in
  // memory for as long as the answer is kept, also after Clear() and Stop().
  Kept Copy(Time now);

  // Lets go of everything, and goes on with the next key frame.
  void Clear();

  // Lets go of everything, for good. Nothing gets in once this has returned.
  void Stop();

  // What it holds now, with a bit for each picture's own bookkeeping.
  size_t bytes() const;

 private:
  struct Group {
    std::vector<Picture> pictures;
    size_t bytes = 0;
  };

  void Empty();
  void DropOldestGroup();
  void DropOldestSound();
  void Trim(Time now);

  const Limits limits_;
  mutable std::mutex mutex_;
  bool is_stopped_ = false;
  std::deque<Group> groups_;
  // Whether the pictures that come now can't be decoded with what is here.
  bool needs_key_ = true;
  // Only the newest one still grows.
  std::deque<std::shared_ptr<Sound>> sound_;
  size_t bytes_ = 0;
  Time last_shown_;

  // When to ask for a key frame next, and how long to wait after that.
  Time ask_at_;
  Duration wait_ = kAskAgainAfter;
  std::minstd_rand chance_;
};

}  // namespace stream_buffer
