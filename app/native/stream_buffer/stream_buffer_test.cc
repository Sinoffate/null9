// Tests the buffer with made-up pictures and sound. It brings its own time, so it is quick.
#include "stream_buffer.h"

#include <algorithm>
#include <atomic>
#include <cstdio>
#include <string>
#include <thread>

namespace {

using namespace stream_buffer;
using std::chrono::milliseconds;
using std::chrono::minutes;
using std::chrono::seconds;

int problems = 0;

void Expect(bool is_right, const std::string& what) {
  if (is_right) return;
  ++problems;
  std::printf("WRONG: %s\n", what.c_str());
}

constexpr size_t kMegabyte = size_t{1} << 20;
constexpr Limits kClip{seconds(30), 128 * kMegabyte};

double Seconds(Duration duration) { return std::chrono::duration<double>(duration).count(); }

// A made-up stream that goes into one buffer.
struct Stream {
  explicit Stream(Limits limits = kClip) : buffer(limits) {}

  void Send(bool is_key, size_t size = 1000) {
    const std::vector<uint8_t> data(size, static_cast<uint8_t>(number++));
    buffer.AddPicture(format, is_key, 1920, 1080, 90, delay, data.data(), data.size(), now);
  }

  void Hear() {
    const std::vector<int16_t> samples(960, 7);
    buffer.AddSound(samples.data(), 48000, 2, 480, now);
  }

  // 50 pictures a second and sound, with a key frame every `keys`, or when the buffer wants
  // one if that is 0.
  void Run(Duration length, Duration keys, size_t size = 1000) {
    const Time end = now + length;
    while (now < end) {
      bool is_key = keys != Duration::zero() && now >= next_key;
      if (is_key) next_key = now + keys;
      if (now >= next_look) {
        next_look = now + seconds(1);
        if (buffer.WantsKeyFrame(now)) {
          ++asked;
          if (keys == Duration::zero()) is_key = true;
        }
      }
      Send(is_key, size);
      Hear();
      now += milliseconds(10);
      Hear();
      now += milliseconds(10);
      most = std::max(most, buffer.bytes());
    }
  }

  // Whether each picture can be decoded after those in front of it, and nothing is missing.
  bool IsWhole() {
    const Kept kept = buffer.Copy(now);
    if (!kept.pictures.empty() && !kept.pictures[0].is_key) return false;
    for (size_t i = 1; i < kept.pictures.size(); ++i) {
      const Picture& one = kept.pictures[i];
      const Picture& before = kept.pictures[i - 1];
      const auto next = static_cast<uint8_t>((*before.data)[0] + 1);
      if (one.shown_at < before.shown_at) return false;
      if (!one.is_key && ((*one.data)[0] != next || one.format != before.format)) return false;
    }
    return true;
  }

  double KeptSeconds() {
    const Kept kept = buffer.Copy(now);
    return kept.pictures.empty() ? 0 : Seconds(now - kept.pictures[0].came_at);
  }

  StreamBuffer buffer;
  Format format = Format::kH264;
  Duration delay = milliseconds(40);
  Time now = Time(std::chrono::hours(5));
  Time next_key{};
  Time next_look{};
  int number = 0;
  int asked = 0;
  size_t most = 0;
};

void TestLength() {
  Stream stream;
  stream.Send(false);
  Expect(stream.buffer.Copy(stream.now).pictures.empty(), "nothing before the first key frame");
  stream.Run(seconds(20), seconds(2));
  Expect(stream.KeptSeconds() >= 19.9, "all of a short stream");
  stream.Run(minutes(3), seconds(2));
  const double kept = stream.KeptSeconds();
  Expect(kept >= 30 && kept <= 32.1, "30 seconds and the rest of a group, not " +
                                         std::to_string(kept));
  Expect(stream.IsWhole(), "it can be decoded from its start");

  const Kept all = stream.buffer.Copy(stream.now);
  size_t samples = 0;
  for (const auto& sound : all.sound) samples += sound->samples.size();
  const double heard = static_cast<double>(samples) / 96000;
  Expect(heard >= kept && heard <= kept + 1.1, "as much sound as pictures, not " +
                                                   std::to_string(heard));
  const Picture& last = all.pictures.back();
  Expect(last.shown_at - last.came_at == stream.delay, "when a picture is shown");
  Expect(last.width == 1920 && last.height == 1080, "how large it is");
  Expect(last.rotation == 90, "how far to turn it");
}

void TestKeyFrames() {
  Stream stream;
  stream.Run(minutes(5), seconds(0));
  Expect(stream.asked >= 300 / 7 && stream.asked <= 300 / 5 + 1,
         "a key frame every 5 to 7 seconds, not " + std::to_string(stream.asked) + " in 5 minutes");
  const double kept = stream.KeptSeconds();
  Expect(kept >= 30 && kept <= 37.1, "30 seconds without regular key frames, not " +
                                         std::to_string(kept));

  Stream regular;
  regular.Run(minutes(5), seconds(2));
  Expect(regular.asked == 1, "only the first one, when there are enough by themselves");

  Stream still;
  still.Run(seconds(1), seconds(10));
  const int before = still.asked;
  still.Send(true);
  for (int i = 0; i < 20; ++i) {
    still.now += seconds(1);
    if (still.buffer.WantsKeyFrame(still.now)) ++still.asked;
  }
  Expect(still.asked == before, "none while the picture stands still");
  Expect(still.buffer.Copy(still.now).pictures.size() > 1, "a still picture stays");

  Stream silent;
  for (int i = 0; i < 300; ++i) {
    silent.now += seconds(1);
    if (silent.buffer.WantsKeyFrame(silent.now)) ++silent.asked;
  }
  Expect(silent.asked >= 9 && silent.asked <= 15,
         "less and less often without an answer, not " + std::to_string(silent.asked));
}

// Many viewers with a buffer each, whose requests bring a key frame to all of them.
void TestManyViewers() {
  std::vector<std::unique_ptr<Stream>> viewers;
  for (int i = 0; i < 20; ++i) viewers.push_back(std::make_unique<Stream>());
  int requests = 0;
  int key_frames = 0;
  for (int step = 0; step < 300 * 20; ++step) {
    bool is_wanted = false;
    for (size_t i = 0; i < viewers.size(); ++i) {
      viewers[i]->now += milliseconds(50);
      // Each looks once a second, at a moment of its own.
      if (step % 20 == static_cast<int>(i) && viewers[i]->buffer.WantsKeyFrame(viewers[i]->now)) {
        ++requests;
        is_wanted = true;
      }
    }
    if (is_wanted) ++key_frames;
    for (auto& viewer : viewers) viewer->Send(is_wanted);
  }
  Expect(key_frames <= 300 / 5 + 1, "20 viewers cost no more key frames than one, not " +
                                        std::to_string(key_frames));
  Expect(requests <= key_frames, "nobody asks twice");
}

void TestLimits() {
  Stream stream({seconds(30), 20 * kMegabyte});
  stream.Run(minutes(2), seconds(2), 40000);
  Expect(stream.most <= 20 * kMegabyte, "never more than allowed");
  Expect(stream.buffer.bytes() > 10 * kMegabyte, "a heavy stream gets a shorter clip");
  Expect(stream.IsWhole(), "a shorter one can be decoded too");

  Stream endless({seconds(30), 20 * kMegabyte});
  endless.Send(true);
  endless.Run(minutes(1), minutes(9), 40000);
  Expect(endless.most <= 20 * kMegabyte && endless.IsWhole(), "one endless group");

  Stream no_keys;
  no_keys.next_key = no_keys.now + minutes(9);
  no_keys.Send(true);
  for (int i = 0; i < 100 * 50; ++i) {
    no_keys.Send(false, 10);
    no_keys.now += milliseconds(20);
    if (no_keys.KeptSeconds() > 40.1) {
      Expect(false, "nothing older than 40 seconds, whatever the sender does");
      break;
    }
  }

  // All of this would be 640 MB.
  Stream greedy({std::chrono::hours(9), size_t{1} << 40});
  const std::vector<uint8_t> large(kLargestPicture);
  for (int i = 0; i < 40; ++i) {
    greedy.now += milliseconds(100);
    greedy.buffer.AddPicture(Format::kH264, true, 0, 0, 0, seconds(0), large.data(), large.size(),
                             greedy.now);
    greedy.most = std::max(greedy.most, greedy.buffer.bytes());
  }
  Expect(greedy.most <= kMostBytes && greedy.most > kMostBytes / 2, "the most that anyone can ask for");
  Stream patient({std::chrono::hours(9), kMostBytes});
  patient.Run(minutes(4), seconds(2));
  Expect(patient.KeptSeconds() <= 122.1, "the longest that anyone can ask for");

  Stream tiny({seconds(30), kMegabyte});
  tiny.Send(true, 1);
  for (int i = 0; i < 100000; ++i) tiny.Send(false, 1);
  Expect(tiny.buffer.Copy(tiny.now).pictures.size() < 10000, "a flood of tiny pictures counts too");

  Stream old;
  old.Run(seconds(10), seconds(2));
  old.now += seconds(45);
  old.buffer.WantsKeyFrame(old.now);
  Expect(old.buffer.bytes() == 0, "it lets go of what is too old when nothing new comes");
}

void TestBadPictures() {
  Stream stream;
  stream.Send(true);
  stream.Send(false);
  stream.Send(false, 0);
  stream.Send(false);
  Expect(stream.buffer.Copy(stream.now).pictures.size() == 2, "nothing after an empty one");
  stream.Send(true);
  stream.Send(false);
  Expect(stream.buffer.Copy(stream.now).pictures.size() == 4, "a key frame goes on");
  stream.Send(false, kLargestPicture + 1);
  stream.Send(false);
  Expect(stream.buffer.Copy(stream.now).pictures.size() == 4, "nothing after one too large");
  Expect(stream.IsWhole(), "without a gap");

  stream.Send(true);
  stream.format = Format::kAv1;
  stream.Send(false);
  Expect(stream.buffer.Copy(stream.now).pictures.size() == 5, "another format needs a key frame");
  stream.Send(true);
  stream.Send(false);
  Expect(stream.buffer.Copy(stream.now).pictures.size() == 7, "and then goes on");

  Stream times;
  times.delay = -std::chrono::hours(4);
  times.Send(true);
  times.delay = std::chrono::hours(4);
  times.Send(false);
  for (const Picture& picture : times.buffer.Copy(times.now).pictures) {
    Expect(picture.shown_at == times.now, "a time that makes no sense counts as now");
  }
}

void TestSound() {
  Stream stream;
  const std::vector<int16_t> samples(100000, 1);
  stream.buffer.AddSound(samples.data(), 48000, 3, 480, stream.now);
  stream.buffer.AddSound(samples.data(), 0, 2, 480, stream.now);
  stream.buffer.AddSound(samples.data(), -48000, 2, 480, stream.now);
  stream.buffer.AddSound(samples.data(), 400000, 2, 480, stream.now);
  stream.buffer.AddSound(samples.data(), 48000, 2, 40000, stream.now);
  stream.buffer.AddSound(nullptr, 48000, 2, 480, stream.now);
  Expect(stream.buffer.bytes() == 0, "no sound of a kind that WebRTC never gives");

  stream.Hear();
  stream.now += seconds(3);
  stream.Hear();
  Expect(stream.buffer.Copy(stream.now).sound.size() == 2, "a gap in the sound stays one");
  const Kept before = stream.buffer.Copy(stream.now);
  stream.now += milliseconds(10);
  stream.Hear();
  Expect(before.sound.back()->samples.size() == 960, "a copy does not grow");
  stream.now += seconds(60);
  stream.Hear();
  Expect(stream.buffer.Copy(stream.now).sound.size() == 1, "old sound goes, also without pictures");
}

void TestEnd() {
  Stream stream;
  stream.Run(seconds(10), seconds(2));
  stream.buffer.Clear();
  Expect(stream.buffer.bytes() == 0, "empty at once");
  stream.Send(false);
  Expect(stream.buffer.bytes() == 0, "nothing before the next key frame");
  stream.Send(true);
  Expect(stream.buffer.Copy(stream.now).pictures.size() == 1, "then it goes on");

  stream.buffer.Stop();
  stream.Run(seconds(10), seconds(2));
  Expect(stream.buffer.bytes() == 0, "nothing after the end");
  const Kept kept = stream.buffer.Copy(stream.now);
  Expect(kept.pictures.empty() && kept.sound.empty(), "nothing to copy after the end");
  Expect(!stream.buffer.WantsKeyFrame(stream.now + minutes(1)), "it asks for nothing after the end");
}

// Mostly for the thread sanitizer.
void TestThreads() {
  StreamBuffer buffer({seconds(1), 4 * kMegabyte});
  std::atomic<bool> is_over{false};
  std::thread pictures([&] {
    const std::vector<uint8_t> data(5000, 1);
    for (int i = 0; !is_over; ++i) {
      buffer.AddPicture(Format::kH264, i % 50 == 0, 0, 0, 0, seconds(0), data.data(), data.size(),
                        Clock::now());
    }
  });
  std::thread sound([&] {
    const std::vector<int16_t> samples(960, 1);
    while (!is_over) buffer.AddSound(samples.data(), 48000, 2, 480, Clock::now());
  });
  for (int i = 0; i < 300; ++i) {
    buffer.WantsKeyFrame(Clock::now());
    const Kept kept = buffer.Copy(Clock::now());
    Expect(kept.pictures.empty() || kept.pictures[0].is_key, "a copy starts at a key frame");
    if (i % 50 == 0) buffer.Clear();
  }
  buffer.Stop();
  for (int i = 0; i < 100; ++i) {
    Expect(buffer.bytes() == 0, "nothing gets in once it has stopped");
    std::this_thread::sleep_for(milliseconds(1));
  }
  is_over = true;
  pictures.join();
  sound.join();
}

}  // namespace

int main() {
  TestLength();
  TestKeyFrames();
  TestManyViewers();
  TestLimits();
  TestBadPictures();
  TestSound();
  TestEnd();
  TestThreads();
  if (problems == 0) std::printf("All right.\n");
  return problems == 0 ? 0 : 1;
}
