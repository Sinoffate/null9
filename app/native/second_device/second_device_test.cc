// Tests the second sound device. With a sound server on Linux, or a speaker on Windows, it
// also plays there. Ends with 77 if there is none.
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <random>
#include <string>
#include <thread>
#include <vector>

#include "second_device.h"
#include "second_player.h"
#include "sound_sum.h"
#include "track_sound.h"

namespace {

using second_device::kPiece;
using second_device::SecondDevice;
using second_device::SecondPlayer;
using second_device::SoundSum;
using second_device::Standstill;
using second_device::Status;
using second_device::TrackSound;

void Check(bool is_right, const std::string& what) {
  printf("%s: %s\n", is_right ? "ok" : "WRONG", what.c_str());
  if (!is_right)
    exit(1);
}

// A tone of 1 kHz, the same on both channels.
std::vector<int16_t> Tone(size_t from, size_t frames) {
  std::vector<int16_t> tone;
  for (size_t i = from; i < from + frames; ++i) {
    const auto value = static_cast<int16_t>(
        8000 * std::sin(2 * 3.14159265358979 * 1000 * static_cast<double>(i) / 48000));
    tone.insert(tone.end(), {value, value});
  }
  return tone;
}

// Two devices whose clocks differ by `millionths`. Both ask for sound in bursts and late, as
// real ones do.
struct Devices {
  explicit Devices(double millionths) : rate(48000 * (1 + millionths / 1e6)) {}

  void RunUntil(double end) {
    int16_t out[480];
    for (;;) {
      const double push_at = static_cast<double>(pushes) * 0.02 + push_stalled;
      const double pull_at = static_cast<double>(pulls) * 960 / rate + pull_stalled;
      if (std::min(push_at, pull_at) > end)
        return;
      if (push_at <= pull_at) {
        const double now = push_at + late(random);
        for (int i = 0; i < 2 && !is_silent; ++i) {
          player.Push(Tone(frames, kPiece).data(), kPiece, now);
          frames += kPiece;
        }
        ++pushes;
      } else {
        const double now = pull_at + late(random);
        for (int i = 0; i < 4; ++i) {
          player.Pull(out, 240, now);
          heard.insert(heard.end(), out, out + 480);
        }
        ++pulls;
      }
    }
  }

  const double rate;
  SecondPlayer player{40};
  bool is_silent = false;
  // For how long each side stood still so far, in seconds.
  double push_stalled = 0, pull_stalled = 0;
  size_t frames = 0;
  std::vector<int16_t> heard;

 private:
  long pushes = 0, pulls = 0;
  std::mt19937 random{1};
  std::uniform_real_distribution<double> late{0, 0.004};
};

// The largest step between two samples of a tone. A click makes a larger one.
int LargestStep(const std::vector<int16_t>& sound, size_t from) {
  int most = 0;
  for (size_t i = from * 2 + 2; i < sound.size(); ++i)
    most = std::max(most, std::abs(sound[i] - sound[i - 2]));
  return most;
}

void TestClocks() {
  for (const double millionths : {0., 150., -150., 1000., -1000.}) {
    Devices devices(millionths);
    devices.RunUntil(20);
    const auto before = devices.player.state();
    devices.RunUntil(300);
    const auto after = devices.player.state();
    const std::string name = std::to_string(static_cast<int>(millionths));
    Check(after.gaps == 0 && after.jumps == 0, "no gap with clocks off by " + name);
    Check(std::abs(after.held_ms - before.held_ms) < 25, "as late as before, " + name);
    // A step of this tone is at most 1044.
    Check(LargestStep(devices.heard, 48000) < 1100, "no click, " + name);
  }
}

void TestPause() {
  Devices devices(150);
  devices.RunUntil(20);
  devices.is_silent = true;
  devices.RunUntil(80);
  devices.is_silent = false;
  const int gaps = devices.player.state().gaps;
  devices.RunUntil(140);
  const auto state = devices.player.state();
  Check(state.gaps == gaps && state.jumps == 0, "no gap after a pause of the stream");
  Check(std::abs(state.speed - 0.99985) < 0.00005, "keeps the right speed after a pause");
  Check(state.held_ms < 80, "no later after a pause");
}

void TestStall() {
  SecondPlayer player(40);
  int16_t out[960];
  double now = 0;
  const auto run = [&](int pieces, bool does_pull) {
    for (int i = 0; i < pieces; ++i, now += 0.01) {
      player.Push(Tone(0, kPiece).data(), kPiece, now);
      if (does_pull)
        player.Pull(out, kPiece, now);
    }
  };
  run(500, true);
  run(300, false);
  Check(player.state().held_ms < 150, "a device that stalls does not stay late");
  run(500, true);
  Check(std::abs(player.state().speed - 1) < 0.0005, "keeps the right speed after a stall");
}

// A busy computer makes either side stand still for a moment. What is late from then on has to
// be made up for at once. Doing it by speed would change the delay for half a minute, and the
// echo removal can't follow that.
void TestShortStall() {
  for (const bool is_push : {false, true}) {
    Devices devices(150);
    devices.RunUntil(30);
    const double before = devices.player.state().held_ms;
    (is_push ? devices.push_stalled : devices.pull_stalled) = 0.04;
    devices.RunUntil(31);
    const std::string name = is_push ? "WebRTC" : "the device";
    double off = 0, speed = 0;
    for (int second = 32; second < 60; ++second) {
      devices.RunUntil(second);
      const auto state = devices.player.state();
      off = std::max(off, std::abs(state.held_ms - before));
      speed = std::max(speed, std::abs(state.speed - 0.99985));
    }
    Check(off < 10, "as late as before once " + name + " stood still");
    Check(speed < 0.0001, "keeps the right speed once " + name + " stood still");
  }
}

// The same while a stream begins, when the computer is at its busiest.
void TestEarlyStall() {
  for (const bool is_push : {false, true}) {
    for (const double at : {0.5, 1.5, 2.5}) {
      Devices devices(150);
      devices.RunUntil(at);
      (is_push ? devices.push_stalled : devices.pull_stalled) = 0.08;
      devices.RunUntil(8);
      const std::string name = std::string(is_push ? "WebRTC" : "the device") +
                               " stood still after " + std::to_string(at).substr(0, 3) +
                               " seconds";
      double most = 0, least = 1000, speed = 0;
      for (int second = 9; second < 40; ++second) {
        devices.RunUntil(second);
        const auto state = devices.player.state();
        most = std::max(most, state.held_ms);
        least = std::min(least, state.held_ms);
        speed = std::max(speed, std::abs(state.speed - 0.99985));
      }
      printf("%.0f to %.0f ms, speed off by %.5f\n", least, most, speed);
      Check(most < 85 && most - least < 25, "soon in time once " + name);
      Check(speed < 0.0003, "the right speed once " + name);
    }
  }
}

// A system's sound can hang. Then nothing is heard, and the app has to know.
void TestStandstill() {
  Standstill standstill;
  for (double now = 0; now < 10; now += 2)
    Check(!standstill.Look(now, now * 48000), "nothing stands still while sound is taken");
  // A laptop slept between two looks. The speaker has just begun to take sound again.
  Check(!standstill.Look(3600, 500000), "a pause between two looks is no standstill");
  Check(!standstill.Look(3602, 500000), "two seconds are no standstill yet");
  Check(standstill.Look(3606, 500000), "six seconds are a standstill");
  Check(!standstill.Look(3608, 500480), "it is over once sound is taken again");
}

void TestSum() {
  std::vector<std::vector<int16_t>> pieces;
  SoundSum sum([&](const int16_t* piece) {
    pieces.emplace_back(piece, piece + kPiece * 2);
  });
  const auto all = [](int16_t value) { return std::vector<int16_t>(kPiece * 2, value); };
  sum.Add(1, all(100).data());
  sum.Add(2, all(20).data());
  sum.Add(1, all(200).data());
  Check(pieces.size() == 1 && pieces[0] == all(120), "adds up what sounds together");
  sum.Add(1, all(300).data());
  Check(pieces.size() == 2 && pieces[1] == all(200), "goes on when one stream ends");
  sum.Add(2, all(30000).data());
  sum.Add(3, all(30000).data());
  sum.Add(3, all(0).data());
  Check(pieces.size() == 3 && pieces[2] == all(32767), "too loud is cut off, not turned over");
}

void TestTrack() {
  const std::vector<int16_t> one(kPiece, 1000);
  int16_t out[kPiece * 2];
  TrackSound track(0.5f);
  Check(track.Take(one.data(), 16, 48000, 1, kPiece, out) && out[0] == 500 &&
            out[1] == 500 && out[959] == 500,
        "one channel plays on both sides, as loud as chosen");
  std::vector<int16_t> two;
  for (size_t i = 0; i < kPiece; ++i)
    two.insert(two.end(), {1000, -200});
  track.Take(two.data(), 16, 48000, 2, kPiece, out);
  Check(out[958] == 500 && out[959] == -100, "keeps left and right apart");
  track.SetVolume(0);
  track.Take(two.data(), 16, 48000, 2, kPiece, out);
  Check(out[0] > 490 && out[480] > 200 && out[480] < 300 && std::abs(out[958]) < 5,
        "a new volume comes in steps too small to click");
  track.SetVolume(2);
  track.Take(two.data(), 16, 48000, 2, kPiece, out);
  const std::vector<int16_t> loud(kPiece * 2, 30000);
  track.Take(loud.data(), 16, 48000, 2, kPiece, out);
  Check(out[0] == 32767, "too loud is cut off for one track too");
  track.SwitchOn(false);
  Check(!track.Take(one.data(), 16, 48000, 1, kPiece, out),
        "nothing of a track that is off");
  track.SwitchOn(true);
  Check(!track.Take(one.data(), 16, 16000, 1, 160, out), "refuses any other form");
}

double Now() {
  return std::chrono::duration<double>(
             std::chrono::steady_clock::now().time_since_epoch())
      .count();
}

Status WaitWhileOpening(SecondDevice& device) {
  for (int i = 0; i < 500 && device.state().status == Status::kOpening; ++i)
    std::this_thread::sleep_for(std::chrono::milliseconds(10));
  return device.state().status;
}

void TestNoDevice() {
  SecondDevice device;
  Check(device.state().status == Status::kOff, "plays nowhere at first");
  device.Use("No such speaker");
  Check(WaitWhileOpening(device) == Status::kFailed, "says that a speaker is not there");
  device.Use("");
  Check(device.state().status == Status::kOff, "can be turned off");
}

// Answers false if this computer has no speaker of that name.
bool TestDevice(const std::string& name) {
  SecondDevice device;
  device.Use(name);
  if (WaitWhileOpening(device) != Status::kPlaying)
    return false;
  const double begin = Now();
  for (size_t i = 0; i < 300; ++i) {
    device.Add(1, Tone(i * kPiece, kPiece).data());
    std::this_thread::sleep_until(std::chrono::steady_clock::time_point(
        std::chrono::duration_cast<std::chrono::steady_clock::duration>(
            std::chrono::duration<double>(begin + 0.01 * static_cast<double>(i + 1)))));
  }
  const auto state = device.state();
  printf("late by %.0f ms, %d gaps\n", state.late_ms, state.gaps);
  Check(state.status == Status::kPlaying, "still plays after 3 seconds");
  Check(state.gaps == 0, "plays without a gap");
  Check(state.late_ms > 20 && state.late_ms < 250, "knows how late it plays");
  device.Use("");
  return true;
}

}  // namespace

// The first argument names a speaker as the app's list does.
int main(int count, char** arguments) {
  TestSum();
  TestTrack();
  TestClocks();
  TestPause();
  TestStall();
  TestShortStall();
  TestEarlyStall();
  TestStandstill();
  TestNoDevice();
  if (count < 2) {
    printf("No speaker was named, so nothing was played.\n");
    return 77;
  }
  Check(TestDevice(arguments[1]), "plays on the named speaker");
}
