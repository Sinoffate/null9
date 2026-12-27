// Plays tones in three programs, one inside the other, and checks what a share would send.
//
// The first program stands for a game. It starts the second one, which stands for Null9:
// that plays a tone too, as a call would, and starts a third one, as a helper of Null9 would
// be. All of them are this program.
#ifdef _WIN32
#include <windows.h>

#include <mmsystem.h>
#else
#include <pulse/simple.h>
#include <sys/wait.h>
#include <unistd.h>

#include <csignal>
#endif

#include <array>
#include <atomic>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#include "mixer.h"

namespace {

using share_sound::Answer;
using share_sound::kChannels;
using share_sound::kPiece;
using share_sound::kRate;

constexpr int kGame = 1000;
constexpr int kNull9 = 440;
constexpr int kHelper = 1700;
constexpr int kNoSpeaker = 77;

int failures = 0;

void Check(bool is_right, const std::string& what) {
  std::printf("%s  %s\n", is_right ? "ok  " : "FAIL", what.c_str());
  std::fflush(stdout);
  if (!is_right)
    failures++;
}

// 0.1 seconds of a tone, only on the left, which fits its end when repeated.
std::vector<int16_t> Tone(int hertz) {
  std::vector<int16_t> tone(kRate / 10 * kChannels);
  for (size_t i = 0; i < tone.size() / kChannels; i++) {
    tone[i * kChannels] = static_cast<int16_t>(
        8000 * std::sin(2 * 3.14159265358979 * hertz * static_cast<double>(i) / kRate));
  }
  return tone;
}

// How loud one tone is in one channel. The tones above are 8000.
double LoudnessOf(const std::vector<int16_t>& sound, size_t channel,
                  int hertz) {
  double real = 0;
  double other = 0;
  // Every tone here fits 0.1 seconds. In any other length, a loud one would seem to have
  // a little of the others in it.
  const size_t length = sound.size() / kChannels / (kRate / 10) * (kRate / 10);
  for (size_t i = 0; i < length; i++) {
    const double turn = 2 * 3.14159265358979 * hertz * static_cast<double>(i) / kRate;
    real += sound[i * kChannels + channel] * std::cos(turn);
    other += sound[i * kChannels + channel] * std::sin(turn);
  }
  return length == 0 ? 0 : 2 * std::hypot(real, other) / static_cast<double>(length);
}

// Plays a tone until it is destroyed.
class Player {
 public:
  explicit Player(int hertz) {
    const std::vector<int16_t> tone = Tone(hertz);
#ifdef _WIN32
    tone_ = tone;
    WAVEFORMATEX format = {};
    format.wFormatTag = WAVE_FORMAT_PCM;
    format.nChannels = kChannels;
    format.nSamplesPerSec = kRate;
    format.wBitsPerSample = 16;
    format.nBlockAlign = kChannels * 2;
    format.nAvgBytesPerSec = kRate * format.nBlockAlign;
    if (waveOutOpen(&device_, WAVE_MAPPER, &format, 0, 0, 0) !=
        MMSYSERR_NOERROR) {
      return;
    }
    header_.lpData = reinterpret_cast<LPSTR>(tone_.data());
    header_.dwBufferLength = static_cast<DWORD>(tone_.size() * 2);
    header_.dwFlags = WHDR_BEGINLOOP | WHDR_ENDLOOP;
    header_.dwLoops = 0xffffffff;
    waveOutPrepareHeader(device_, &header_, sizeof(header_));
    is_playing_ = waveOutWrite(device_, &header_, sizeof(header_)) ==
                  MMSYSERR_NOERROR;
#else
    const pa_sample_spec format = {PA_SAMPLE_S16NE, kRate, kChannels};
    pa_simple* speaker =
        pa_simple_new(nullptr, "Test", PA_STREAM_PLAYBACK, nullptr, "Tone",
                      &format, nullptr, nullptr, nullptr);
    if (speaker == nullptr)
      return;
    is_playing_ = true;
    thread_ = std::thread([this, tone, speaker] {
      while (is_playing_)
        pa_simple_write(speaker, tone.data(), tone.size() * 2, nullptr);
      pa_simple_free(speaker);
    });
#endif
  }

  ~Player() {
#ifdef _WIN32
    if (device_ != nullptr) {
      waveOutReset(device_);
      waveOutUnprepareHeader(device_, &header_, sizeof(header_));
      waveOutClose(device_);
    }
#else
    is_playing_ = false;
    if (thread_.joinable())
      thread_.join();
#endif
  }

  bool is_playing() const { return is_playing_; }

 private:
#ifdef _WIN32
  std::vector<int16_t> tone_;
  HWAVEOUT device_ = nullptr;
  WAVEHDR header_ = {};
  bool is_playing_ = false;
#else
  std::atomic<bool> is_playing_{false};
  std::thread thread_;
#endif
};

// Runs this program again. It ends with this one at the latest.
class Child {
 public:
  Child(const std::string& program, const std::string& part) {
#ifdef _WIN32
    std::string command = "\"" + program + "\" " + part;
    STARTUPINFOA start = {};
    start.cb = sizeof(start);
    PROCESS_INFORMATION made = {};
    if (CreateProcessA(nullptr, command.data(), nullptr, nullptr, FALSE, 0,
                       nullptr, nullptr, &start, &made)) {
      CloseHandle(made.hThread);
      handle_ = made.hProcess;
      process_ = made.dwProcessId;
    }
#else
    const pid_t made = fork();
    if (made == 0) {
      execl(program.c_str(), program.c_str(), part.c_str(), nullptr);
      _exit(1);
    }
    process_ = static_cast<uint32_t>(made);
#endif
  }

  uint32_t process() const { return process_; }

  int Wait() {
#ifdef _WIN32
    DWORD code = 1;
    WaitForSingleObject(handle_, INFINITE);
    GetExitCodeProcess(handle_, &code);
    return static_cast<int>(code);
#else
    int status = 0;
    waitpid(static_cast<pid_t>(process_), &status, 0);
    return WIFEXITED(status) ? WEXITSTATUS(status) : 1;
#endif
  }

  void Stop() {
#ifdef _WIN32
    TerminateProcess(handle_, 0);
#else
    kill(static_cast<pid_t>(process_), SIGKILL);
#endif
    Wait();
  }

 private:
#ifdef _WIN32
  HANDLE handle_ = nullptr;
#endif
  uint32_t process_ = 0;
};

void Sleep(int milliseconds) {
  std::this_thread::sleep_for(std::chrono::milliseconds(milliseconds));
}

class Recording {
 public:
  share_sound::Take take() {
    return [this](const int16_t* samples) {
      std::lock_guard<std::mutex> lock(mutex_);
      sound_.insert(sound_.end(), samples, samples + kPiece * kChannels);
    };
  }

  // What comes in the next second.
  std::vector<int16_t> Second() {
    {
      std::lock_guard<std::mutex> lock(mutex_);
      sound_.clear();
    }
    Sleep(1000);
    std::lock_guard<std::mutex> lock(mutex_);
    return sound_;
  }

 private:
  std::mutex mutex_;
  std::vector<int16_t> sound_;
};

void TestQueue() {
  using share_sound::Queue;
  const std::vector<int16_t> sound(kPiece * kChannels, 5);
  const auto pull = [](Queue& queue) {
    std::array<int32_t, kPiece * kChannels> sum{};
    queue.Pull(sum.data());
    return sum[0] == 5 && sum.back() == 5;
  };
  const auto push = [&](Queue& queue, int pieces) {
    for (int i = 0; i < pieces; i++)
      queue.Push(sound.data(), kPiece);
  };

  Queue even;
  push(even, 2);
  Check(!pull(even), "a sound waits for 30 ms");
  push(even, 1);
  bool is_whole = true;
  for (int i = 0; i < 50; i++) {
    is_whole = is_whole && pull(even);
    push(even, 1);
  }
  Check(is_whole, "an even sound has no gaps");
  Check(even.size() == 3 * kPiece, "and does not fall behind");

  Queue late;
  push(late, 3);
  int gaps = 0;
  for (int i = 0; i < 40; i++) {
    // Five pieces at once, every 50 ms.
    if (i % 5 == 4)
      push(late, 5);
    gaps += pull(late) ? 0 : 1;
  }
  int later = 0;
  for (int i = 0; i < 200; i++) {
    if (i % 5 == 4)
      push(late, 5);
    later += pull(late) ? 0 : 1;
  }
  Check(gaps > 0 && later == 0, "after coming too late, it waits for longer");

  Queue full;
  push(full, 100);
  Check(full.size() <= 9 * kPiece, "what waits too long is dropped");
}

// Stands for Null9.
int TestSharing(const std::string& program) {
  std::unique_ptr<share_sound::ShareSound> share;
  Recording heard;
  Check(share_sound::StartProgram(share_sound::OwnProcess(), heard.take(),
                                  &share) == Answer::kIsOurs,
        "Null9's own window has no sound");
#ifndef _WIN32
  Check(share_sound::StartProgram(static_cast<uint32_t>(getppid()),
                                  heard.take(), &share) == Answer::kIsOurs,
        "nor has the window of a program that started Null9");
#endif

  const Player call(kNull9);
  Child helper(program, "helper");
  Sleep(1000);
  Answer answer = share_sound::StartAll(heard.take(), &share,
                                        share_sound::OwnProcess());
  Check(answer == Answer::kStarted, "all sound can be recorded");
  if (answer == Answer::kStarted) {
    Sleep(1000);
    const std::vector<int16_t> sound = heard.Second();
    std::printf("      game %.0f, right %.2f, Null9 %.2f, helper %.2f\n",
                LoudnessOf(sound, 0, kGame), LoudnessOf(sound, 1, kGame),
                LoudnessOf(sound, 0, kNull9), LoudnessOf(sound, 0, kHelper));
    Check(sound.size() > kRate * kChannels * 95 / 100 &&
              sound.size() < kRate * kChannels * 105 / 100,
          "it comes at the right speed");
    Check(LoudnessOf(sound, 0, kGame) > 4000, "the game is in it");
    Check(LoudnessOf(sound, 1, kGame) < 1, "left and right stay apart");
    Check(LoudnessOf(sound, 0, kNull9) < 1, "the call is not in it");
    Check(LoudnessOf(sound, 0, kHelper) < 1,
          "what a helper of Null9 plays is not in it");
  }
  share.reset();

  answer = share_sound::StartProgram(helper.process(), heard.take(), &share);
  Check(answer == Answer::kStarted, "one program can be recorded");
  if (answer == Answer::kStarted) {
    Sleep(1000);
    const std::vector<int16_t> sound = heard.Second();
    Check(LoudnessOf(sound, 0, kHelper) > 4000, "that program is in it");
    Check(LoudnessOf(sound, 0, kGame) < 1, "other programs are not in it");
    Check(LoudnessOf(sound, 0, kNull9) < 1, "and neither is the call");
  }
  share.reset();
  Check(heard.Second().empty(), "nothing comes after the end");
  helper.Stop();
  return failures == 0 ? 0 : 1;
}

}  // namespace

int main(int count, char** arguments) {
  const std::string part = count > 1 ? arguments[1] : "";
  if (part == "helper") {
    const Player player(kHelper);
    Sleep(60000);
    return 0;
  }
  if (part == "null9")
    return TestSharing(arguments[0]);

  TestQueue();
  const Player game(kGame);
  if (!game.is_playing()) {
    // Whoever runs this decides whether that is all right.
    std::printf("This computer has no speaker, so nothing was recorded.\n");
    return failures == 0 ? kNoSpeaker : 1;
  }
  Child null9(arguments[0], "null9");
  return null9.Wait() == 0 && failures == 0 ? 0 : 1;
}
