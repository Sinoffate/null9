// A room with sound devices whose clocks differ, on Linux.
//
// Each device is a pipe of PulseAudio. This reads what the devices play and writes what the
// microphone hears, each at the pace of its own clock. A pipe takes only as much as was read,
// so PulseAudio and the trial really have to follow that clock.
//
// room <folder> <seconds> [name=value ...], as in run.py.
#include <fcntl.h>
#include <signal.h>
#include <sys/prctl.h>
#include <unistd.h>

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <map>
#include <string>
#include <thread>
#include <vector>

namespace {

std::map<std::string, double> numbers;

double Number(const char* name, double otherwise) {
  auto it = numbers.find(name);
  return it == numbers.end() ? otherwise : it->second;
}

double Now() {
  return std::chrono::duration<double>(std::chrono::steady_clock::now().time_since_epoch())
      .count();
}

float Noise() {
  static uint32_t seed = 1;
  seed = seed * 1664525 + 1013904223;
  return static_cast<int32_t>(seed) / 2147483648.f;
}

constexpr int kTaps = 4800;

// The way from a speaker to the microphone: 1.5 m straight, then a room that fades by 60 dB in
// 0.3 s. Its loudness is 1.
std::vector<float> MakeRoom() {
  std::vector<float> room(kTaps);
  room[210] = 1;
  for (int i = 211; i < kTaps; ++i)
    room[i] = 0.12f * Noise() * std::exp(-6.9f * (i - 210) / (0.3f * 48000));
  float sum = 0;
  for (float tap : room)
    sum += tap * tap;
  for (float& tap : room)
    tap /= std::sqrt(sum);
  return room;
}

struct Speaker {
  Speaker(const std::string& folder, const char* name, const std::vector<float>& room)
      : room(room), rate(48000 * (1 + Number((std::string(name) + "_ppm").c_str(), 0) / 1e6)),
        volume(static_cast<float>(Number((std::string(name) + "_volume").c_str(), 0))),
        late(Number((std::string(name) + "_late_ms").c_str(), 0) / 1000),
        bends(Number("bends", 0) != 0) {
    pipe = open((folder + "/" + name).c_str(), O_RDONLY | O_NONBLOCK);
    if (pipe < 0) {
      perror(name);
      exit(1);
    }
    fcntl(pipe, F_SETPIPE_SZ, 16384);
    copy = fopen((folder + "/" + name + ".raw").c_str(), "wb");
  }

  // Plays everything that is due by `now`.
  void Play(double now) {
    const long due = static_cast<long>((now - begin) * rate) - played;
    if (due <= 0)
      return;
    in.assign(due * 2, 0);
    size_t got = left_over.size();
    std::copy(left_over.begin(), left_over.end(), reinterpret_cast<char*>(in.data()));
    left_over.clear();
    while (got < in.size() * 2) {
      const ssize_t more =
          read(pipe, reinterpret_cast<char*>(in.data()) + got, in.size() * 2 - got);
      if (more <= 0)
        break;
      got += more;
    }
    // Whole frames only. The device plays silence when there is nothing.
    const size_t whole = got / 4 * 4;
    left_over.assign(reinterpret_cast<char*>(in.data()) + whole,
                     reinterpret_cast<char*>(in.data()) + got);
    std::fill(in.begin() + whole / 2, in.end(), 0);
    empty += due - static_cast<long>(whole / 4);
    if (keeps)
      fwrite(in.data(), 2, in.size(), copy);
    played += due;
    if (volume == 0)
      return;
    for (long i = 0; i < due; ++i) {
      float sample = (in[2 * i] + in[2 * i + 1]) / 65536.f * volume;
      // A small speaker that is turned up.
      if (bends)
        sample = std::tanh(4 * sample) / 4 + 0.5f * sample * sample;
      dry.push_back(sample);
    }
    if (dry.size() < kTaps + due)
      dry.insert(dry.begin(), kTaps + due - dry.size(), 0.f);
    for (long i = 0; i < due; ++i) {
      const float* end = &dry[dry.size() - due + i];
      float sum = 0;
      for (int tap = 0; tap < kTaps; ++tap)
        sum += room[tap] * end[-tap];
      heard.push_back(sum);
    }
    dry.erase(dry.begin(), dry.end() - kTaps);
    if (heard.size() > 480000) {
      heard.erase(heard.begin(), heard.begin() + 240000);
      dropped += 240000;
    }
  }

  // What arrives at the microphone at a moment.
  float At(double when) const {
    if (volume == 0)
      return 0;
    const double place = (when - begin - late) * rate - static_cast<double>(dropped);
    const long i = static_cast<long>(std::floor(place));
    if (i < 1 || i + 2 >= static_cast<long>(heard.size()))
      return 0;
    const float x = static_cast<float>(place - i);
    const float a = heard[i - 1], b = heard[i], c = heard[i + 1], d = heard[i + 2];
    return b + 0.5f * x * (c - a + x * (2 * a - 5 * b + 4 * c - d + x * (3 * (b - c) + d - a)));
  }

  std::vector<float> room;
  double rate;
  float volume;
  double late, begin = 0;
  bool bends, keeps = true;
  int pipe;
  FILE* copy;
  long played = 0, empty = 0, dropped = 0;
  std::vector<int16_t> in;
  std::vector<char> left_over;
  std::vector<float> dry, heard;
};

}  // namespace

int main(int argc, char** argv) {
  const std::string folder = argv[1];
  const double seconds = atof(argv[2]);
  for (int i = 3; i < argc; ++i) {
    const std::string text = argv[i];
    const size_t at = text.find('=');
    numbers[text.substr(0, at)] = atof(text.c_str() + at + 1);
  }
  signal(SIGPIPE, SIG_IGN);
  prctl(PR_SET_TIMERSLACK, 50000);

  const auto room = MakeRoom();
  std::vector<Speaker> speakers;
  for (const char* name : {"first", "second", "plain"})
    if (Number(name, 0) != 0)
      speakers.emplace_back(folder, name, room);
  const int microphone = open((folder + "/microphone").c_str(), O_WRONLY | O_NONBLOCK);
  if (microphone < 0) {
    perror("microphone");
    return 1;
  }
  fcntl(microphone, F_SETPIPE_SZ, 8192);
  FILE* echo_copy = fopen((folder + "/echo.raw").c_str(), "wb");

  // The person at the microphone, one channel at 48 kHz.
  std::vector<int16_t> person;
  if (FILE* file = fopen((folder + "/person.raw").c_str(), "rb")) {
    int16_t piece[4096];
    for (size_t got; (got = fread(piece, 2, 4096, file)) > 0;)
      person.insert(person.end(), piece, piece + got);
    fclose(file);
  }

  const double rate = 48000 * (1 + Number("microphone_ppm", 0) / 1e6);
  const double person_from = Number("person_from", 1e9), person_to = Number("person_to", 1e9);
  const float hiss = static_cast<float>(std::pow(10, Number("hiss_db", -65) / 20) * 1.73);
  const double begin = Now();
  for (auto& speaker : speakers)
    speaker.begin = begin;
  long written = 0, lost = 0;
  std::vector<int16_t> out, echo;
  // Everything above needs its begin on record before the trial starts.
  FILE* log = fopen((folder + "/room.log").c_str(), "w");
  fprintf(log, "%.6f begins\n", begin);
  fflush(log);

  for (;;) {
    const double now = Now();
    if (now - begin > seconds)
      break;
    for (auto& speaker : speakers)
      speaker.Play(now);
    // 10 ms later, so that all speakers have played until then.
    const long due = static_cast<long>((now - 0.010 - begin) * rate) - written;
    if (due > 0) {
      out.resize(due);
      echo.resize(due);
      for (long i = 0; i < due; ++i) {
        const double at = (written + i) / rate;
        float sum = 0;
        for (const auto& speaker : speakers)
          sum += speaker.At(begin + at);
        echo[i] = static_cast<int16_t>(std::clamp(sum * 32768, -32768.f, 32767.f));
        sum += hiss * Noise();
        if (at >= person_from && at < person_to && !person.empty())
          sum += person[static_cast<size_t>((at - person_from) * rate) % person.size()] / 32768.f;
        out[i] = static_cast<int16_t>(std::clamp(sum * 32768, -32768.f, 32767.f));
      }
      written += due;
      if (Number("keep_echo", 1) != 0)
        fwrite(echo.data(), 2, echo.size(), echo_copy);
      const ssize_t done = write(microphone, out.data(), out.size() * 2);
      if (done < static_cast<ssize_t>(out.size() * 2))
        lost += static_cast<long>(out.size()) - std::max<ssize_t>(done, 0) / 2;
    }
    std::this_thread::sleep_for(std::chrono::milliseconds(3));
  }
  for (const auto& speaker : speakers)
    fprintf(log, "0 empty_frames %ld of %ld\n", speaker.empty, speaker.played);
  fprintf(log, "0 lost_microphone_frames %ld\n", lost);
  fclose(log);
  fflush(nullptr);
  _exit(0);
}
