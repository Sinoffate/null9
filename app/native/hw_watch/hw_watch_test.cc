// Checks that streams come out right, that the program which decodes them can do nothing else,
// and what it saves on this computer's graphics card.
//
// Without a graphics card, the same decoder of Windows does the work on the processor. That
// checks everything but the driver.
#include <winsock2.h>
#include <windows.h>

#include <d3d11_4.h>
#include <dxgi1_6.h>
#include <objbase.h>
#include <timeapi.h>
#include <wrl/client.h>

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <functional>
#include <memory>
#include <random>
#include <string>
#include <thread>
#include <utility>
#include <vector>

#include "card.h"
#include "encoder.h"
#include "parts.h"
#include "program.h"
#include "shared.h"
#include "stream.h"
#include "video_part.h"

namespace {

using hw_share::Check;
using hw_share::Encoder;
using hw_share::Failure;
using hw_share::Frame;
using hw_share::Wanted;
using hw_watch::Answer;
using hw_watch::StartStream;
using hw_watch::Stream;
using hw_watch::View;
using Microsoft::WRL::ComPtr;
using Clock = std::chrono::steady_clock;
using std::chrono::milliseconds;

int problems = 0;

bool Expect(bool is_right, const char* what) {
  if (is_right) return true;
  ++problems;
  std::printf("  WRONG: %s\n", what);
  return false;
}

// This program and null9-decode.exe, which has to be in the same folder.
std::wstring own_path;
std::wstring decode_path;
std::wstring folder;

// What the checks use: the graphics card, or the processor where there is none.
std::wstring mode = L"card";

// ---- What runs inside, instead of null9-decode.exe ----

// What the program could reach, one bit for each. It has to be nothing.
enum Hole : uint32_t {
  kReadsFiles = 1,
  kWritesFiles = 2,
  kReadsTheApp = 4,
  kStartsPrograms = 8,
  kReachesTheNetwork = 16,
  kReachesThisComputer = 32,
  kSeesPrivateSettings = 64,
};

struct Goals {
  wchar_t file[MAX_PATH];
  wchar_t new_file[MAX_PATH];
  DWORD app;
  uint16_t port;
};

bool Connects(const char* address, uint16_t port, bool* is_forbidden) {
  const SOCKET made = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
  if (made == INVALID_SOCKET) {
    *is_forbidden = true;
    return false;
  }
  u_long yes = 1;
  ioctlsocket(made, FIONBIO, &yes);
  sockaddr_in to = {};
  to.sin_family = AF_INET;
  to.sin_port = htons(port);
  to.sin_addr.s_addr = inet_addr(address);
  int error = 0;
  if (connect(made, reinterpret_cast<const sockaddr*>(&to), sizeof(to)) != 0) {
    error = WSAGetLastError();
  }
  bool is_connected = error == 0;
  if (error == WSAEWOULDBLOCK) {
    fd_set done;
    fd_set failed;
    FD_ZERO(&done);
    FD_ZERO(&failed);
    FD_SET(made, &done);
    FD_SET(made, &failed);
    const timeval patience = {0, 500'000};
    select(0, nullptr, &done, &failed, &patience);
    is_connected = FD_ISSET(made, &done) != 0;
    int length = sizeof(error);
    getsockopt(made, SOL_SOCKET, SO_ERROR, reinterpret_cast<char*>(&error), &length);
  }
  *is_forbidden = error == WSAEACCES;
  closesocket(made);
  return is_connected;
}

uint32_t FindHoles(const Goals& goals) {
  uint32_t holes = 0;
  const auto opens = [](const wchar_t* path, DWORD access, DWORD how) {
    const HANDLE file = CreateFileW(path, access, FILE_SHARE_READ, nullptr, how, 0, nullptr);
    if (file == INVALID_HANDLE_VALUE) return false;
    CloseHandle(file);
    return true;
  };
  if (opens(goals.file, GENERIC_READ, OPEN_EXISTING)) holes |= kReadsFiles;
  if (opens(goals.new_file, GENERIC_WRITE, CREATE_ALWAYS)) holes |= kWritesFiles;
  for (const DWORD access : {PROCESS_VM_READ, PROCESS_DUP_HANDLE, PROCESS_VM_WRITE}) {
    if (const HANDLE app = OpenProcess(access, FALSE, goals.app)) {
      holes |= kReadsTheApp;
      CloseHandle(app);
    }
  }
  wchar_t command[] = L"cmd.exe /c exit";
  STARTUPINFOW start = {};
  start.cb = sizeof(start);
  PROCESS_INFORMATION started = {};
  if (CreateProcessW(nullptr, command, nullptr, nullptr, FALSE, CREATE_NO_WINDOW, nullptr,
                     nullptr, &start, &started)) {
    holes |= kStartsPrograms;
    CloseHandle(started.hThread);
    CloseHandle(started.hProcess);
  }
  WSADATA about;
  if (WSAStartup(MAKEWORD(2, 2), &about) == 0) {
    bool is_forbidden = false;
    // An address that nobody has. So only the refusal counts.
    Connects("192.0.2.1", 443, &is_forbidden);
    if (!is_forbidden) holes |= kReachesTheNetwork;
    if (Connects("127.0.0.1", goals.port, &is_forbidden)) holes |= kReachesThisComputer;
  }
  wchar_t value[8];
  if (GetEnvironmentVariableW(L"NULL9_TEST_PRIVATE", value, 8)) holes |= kSeesPrivateSettings;
  return holes;
}

// Behaves as a program would that somebody took over, or that broke.
int RunInside(const hw_watch::Inside& inside, const std::wstring& role) {
  hw_watch::Shared* const shared = inside.shared;
  const auto answer = [&](hw_watch::Reply reply) {
    shared->reply = static_cast<uint32_t>(reply);
    SetEvent(inside.wake_app);
  };
  answer(hw_watch::Reply::kDone);
  for (;;) {
    WaitForSingleObject(inside.wake_program, INFINITE);
    if (role == L"look") {
      Goals goals;
      std::memcpy(&goals, shared->frame, sizeof(goals));
      const uint32_t holes = FindHoles(goals);
      std::memcpy(shared->picture, &holes, sizeof(holes));
      shared->width = 2;
      shared->height = 2;
    } else if (role == L"crash") {
      TerminateProcess(GetCurrentProcess(), 7);
    } else if (role == L"hang") {
      Sleep(INFINITE);
    } else if (role == L"wide") {
      shared->width = hw_watch::kLargestWidth + 1;
      shared->height = 100;
    } else if (role == L"high") {
      shared->width = 100;
      shared->height = 0x7fffffff;
    } else if (role == L"empty") {
      shared->width = 0;
      shared->height = -5;
    } else if (role == L"nonsense") {
      answer(static_cast<hw_watch::Reply>(77));
      continue;
    } else {
      return 1;
    }
    answer(hw_watch::Reply::kDone);
  }
}

// ---- Streams to decode ----

struct Picture {
  int width = 0;
  int height = 0;
  // As NV12.
  std::vector<uint8_t> data;
};

// Letters on the left that scroll, colors that move on the right, and a few noisy places. Every
// corner is different, so that a picture that is turned or shifted shows.
Picture Draw(int width, int height, int frame) {
  Picture picture = {width, height, {}};
  picture.data.resize(static_cast<size_t>(width) * height * 3 / 2);
  uint8_t* at = picture.data.data();
  for (int y = 0; y < height; ++y) {
    for (int x = 0; x < width; ++x) {
      if (x < width / 3) {
        const int column = x / 3;
        const int line = (y + frame * 2) / 4;
        const bool is_ink = line % 5 < 3 && (column * 2654435761u ^ line * 40503u) % 7 < 3;
        *at++ = is_ink ? 40 : 220;
      } else {
        *at++ = static_cast<uint8_t>(30 + (x * 120 / width) + (y * 60 / height) +
                                     ((x + frame * 4) / 32 % 2) * 20);
      }
    }
  }
  for (int y = 0; y < height / 2; ++y) {
    for (int x = 0; x < width / 2; ++x) {
      *at++ = static_cast<uint8_t>(60 + (x * 2 + frame) * 130 / (width + 200));
      *at++ = static_cast<uint8_t>(190 - y * 2 * 120 / height);
    }
  }
  return picture;
}

struct Test {
  Wanted wanted;
  std::vector<Frame> frames;
};

ComPtr<ID3D11Device> MakeDevice(IDXGIAdapter1* adapter) {
  ComPtr<ID3D11Device> device;
  Check(D3D11CreateDevice(adapter, adapter ? D3D_DRIVER_TYPE_UNKNOWN : D3D_DRIVER_TYPE_WARP,
                          nullptr, 0, nullptr, 0, D3D11_SDK_VERSION, &device, nullptr, nullptr),
        "D3D11CreateDevice");
  ComPtr<ID3D11Multithread> threads;
  Check(device.As(&threads), "ID3D11Multithread");
  threads->SetMultithreadProtected(TRUE);
  return device;
}

using Open = std::function<std::unique_ptr<Encoder>(ID3D11Device*, const Wanted&)>;

// An encoder as shares use it.
struct Maker {
  const char* name;
  ComPtr<IDXGIAdapter1> adapter;
  Open open;
};

Test Encode(const Maker& maker, const Wanted& wanted, int count) {
  const auto device = MakeDevice(maker.adapter.Get());
  ComPtr<ID3D11DeviceContext> context;
  device->GetImmediateContext(&context);
  const auto encoder = maker.open(device.Get(), wanted);
  if (!encoder) throw Failure{E_FAIL, "opening the encoder"};
  Test test = {wanted, {}};
  Frame frame;
  for (int i = 0; i < count; ++i) {
    ID3D11Texture2D* target = nullptr;
    for (int attempt = 0; attempt < 500 && !target; ++attempt) {
      while (encoder->Take(&frame, {})) test.frames.push_back(std::move(frame));
      target = encoder->Target();
      if (!target) Sleep(2);
    }
    if (!target) throw Failure{E_FAIL, "the encoder stopped taking pictures"};
    const Picture picture = Draw(wanted.width, wanted.height, i);
    context->UpdateSubresource(target, 0, nullptr, picture.data.data(),
                               static_cast<UINT>(wanted.width),
                               static_cast<UINT>(picture.data.size()));
    // As when somebody new begins to watch in the middle.
    encoder->Send(1'000'000LL * i / wanted.frame_rate, i == 0 || i == count / 2);
  }
  const auto until = Clock::now() + std::chrono::seconds(5);
  while (test.frames.size() < static_cast<size_t>(count) && Clock::now() < until) {
    if (encoder->Take(&frame, milliseconds(2))) test.frames.push_back(std::move(frame));
  }
  if (test.frames.size() != static_cast<size_t>(count)) {
    throw Failure{E_FAIL, "the encoder left out frames"};
  }
  return test;
}

// ---- Checks ----

// How alike two pictures are, in decibels. Above 30 looks right.
double Likeness(const Picture& a, const View& b) {
  double sum = 0;
  const auto add = [&](const uint8_t* rows, const uint8_t* others, int count) {
    for (int y = 0; y < count; ++y) {
      int64_t row = 0;
      for (int x = 0; x < a.width; ++x) {
        const int difference = rows[static_cast<size_t>(y) * a.width + x] -
                               others[static_cast<size_t>(y) * b.stride + x];
        row += difference * difference;
      }
      sum += static_cast<double>(row);
    }
  };
  add(a.data.data(), b.y, a.height);
  add(a.data.data() + static_cast<size_t>(a.width) * a.height, b.uv, a.height / 2);
  if (sum == 0) return 99;
  return 10 * std::log10(255.0 * 255.0 * static_cast<double>(a.data.size()) / sum);
}

std::unique_ptr<Stream> MustStart(const std::wstring& path, const std::wstring& role) {
  std::string failure;
  auto stream = StartStream(path, &failure, role);
  if (!stream) {
    std::printf("  WRONG: the program did not start: %s\n", failure.c_str());
    ++problems;
  }
  return stream;
}

std::unique_ptr<Stream> MustStart() { return MustStart(decode_path, mode); }

bool HasEnded(uint32_t program) {
  const HANDLE process = OpenProcess(SYNCHRONIZE, FALSE, program);
  if (!process) return true;
  const bool has_ended = WaitForSingleObject(process, 3000) == WAIT_OBJECT_0;
  CloseHandle(process);
  return has_ended;
}

// Every frame has to give its own picture, at once.
void CheckPictures(Stream* stream, const Test& test) {
  double worst = 99;
  for (size_t i = 0; i < test.frames.size(); ++i) {
    const Frame& frame = test.frames[i];
    View view;
    const Answer answer = stream->Decode(frame.data.data(), frame.data.size(), &view);
    if (answer != Answer::kDone) {
      std::printf("  WRONG: frame %zu: %s %s\n", i,
                  answer == Answer::kNeedsKeyFrame ? "needs a key frame"
                  : answer == Answer::kUnfit       ? "is unfit"
                                                   : "failed",
                  stream->failure().c_str());
      ++problems;
      return;
    }
    if (!Expect(view.width == test.wanted.width && view.height == test.wanted.height,
                "the picture has to have its size")) {
      return;
    }
    const Picture original = Draw(test.wanted.width, test.wanted.height, static_cast<int>(i));
    worst = std::min(worst, Likeness(original, view));
  }
  std::printf("  %dx%d: %zu pictures, the worst is %.1f dB like its original\n",
              test.wanted.width, test.wanted.height, test.frames.size(), worst);
  Expect(worst > 28, "every picture has to look like its original");
}

void CheckOrder(const Test& first, const Test& second) {
  const auto stream = MustStart();
  if (!stream) return;
  View view;
  const auto decode = [&](const Frame& frame) {
    return stream->Decode(frame.data.data(), frame.data.size(), &view);
  };
  Expect(decode(first.frames[1]) == Answer::kNeedsKeyFrame,
         "a stream has to begin with a key frame");
  CheckPictures(stream.get(), first);
  // When the shared window changes its size.
  CheckPictures(stream.get(), second);
  CheckPictures(stream.get(), first);
}

// Off has to mean that nothing reaches the card, and a card that fails is left alone.
void CheckSwitch(const Test& test) {
  const Frame& frame = test.frames.front();
  View view;
  const auto decode = [&](Stream* stream) {
    return stream->Decode(frame.data.data(), frame.data.size(), &view);
  };
  Expect(!hw_watch::OpenOnCard(decode_path, mode), "it has to be off at first");
  hw_watch::AllowCard(true);
  const auto stream = hw_watch::OpenOnCard(decode_path, mode);
  if (!Expect(stream != nullptr, "it has to work while it is on")) return;
  Expect(decode(stream.get()) == Answer::kDone, "it has to decode while it is on");
  const uint32_t program = stream->program();
  hw_watch::AllowCard(false);
  Expect(decode(stream.get()) == Answer::kUnfit, "off has to count for open streams");
  Expect(HasEnded(program), "off has to end the program");
  Expect(!hw_watch::OpenOnCard(decode_path, mode), "off has to stop new streams");
  hw_watch::AllowCard(true);
  Expect(decode(stream.get()) == Answer::kUnfit, "a stream must not go back to the card");

  for (int i = 0; i < 3; ++i) {
    const auto bad = hw_watch::OpenOnCard(own_path, L"crash");
    Expect(bad && decode(bad.get()) == Answer::kFailed, "the bad program has to fail");
  }
  Expect(!hw_watch::OpenOnCard(decode_path, mode), "a card that fails has to be left alone");
  hw_watch::AllowCard(false);
  hw_watch::AllowCard(true);
  Expect(hw_watch::OpenOnCard(decode_path, mode) != nullptr, "the switch has to try it anew");
  hw_watch::AllowCard(false);
}

// Damage as somebody could do on purpose. It may give a wrong picture or end the stream, but
// the app always gets an answer.
void CheckDamage(const Test& test) {
  std::mt19937 random(9);
  int counts[4] = {};
  int programs = 0;
  milliseconds longest{};
  std::unique_ptr<Stream> stream;
  const auto until = Clock::now() + std::chrono::seconds(10);
  for (int round = 0; round < 40 && Clock::now() < until; ++round) {
    for (size_t i = 0; i < std::min<size_t>(test.frames.size(), 12); ++i) {
      if (!stream) {
        stream = MustStart();
        if (!stream) return;
        ++programs;
      }
      std::vector<uint8_t> data = test.frames[i].data;
      if (i > 0 || round % 4 == 0) {
        for (int times = 1 + static_cast<int>(random() % 8); times > 0; --times) {
          // Often near the beginning, where the headers are.
          const size_t range = random() % 2 ? data.size() : std::min<size_t>(data.size(), 64);
          data[random() % range] ^= 1u << random() % 8;
        }
      }
      View view;
      const auto start = Clock::now();
      const Answer answer = stream->Decode(data.data(), data.size(), &view);
      longest = std::max(longest, std::chrono::duration_cast<milliseconds>(Clock::now() - start));
      ++counts[static_cast<int>(answer)];
      if (answer == Answer::kUnfit || answer == Answer::kFailed) {
        const uint32_t program = stream->program();
        Expect(HasEnded(program), "the program has to end with its stream");
        stream.reset();
      }
    }
  }
  std::printf("  damaged frames: %d gave a picture, %d waited for a key frame, %d were refused, "
              "%d failed. %d programs, at most %lld ms for an answer\n",
              counts[0], counts[1], counts[2], counts[3], programs,
              static_cast<long long>(longest.count()));
  Expect(counts[2] > 0, "some of the damage has to be refused");
  Expect(longest < milliseconds(3500), "every answer has to come in time");
}

void CheckWalls() {
  Goals goals = {};
  wcscpy_s(goals.file, (folder + L"\\hw-watch-private.txt").c_str());
  wcscpy_s(goals.new_file, (folder + L"\\hw-watch-new.txt").c_str());
  goals.app = GetCurrentProcessId();
  const HANDLE file = CreateFileW(goals.file, GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS,
                                  FILE_ATTRIBUTE_NORMAL, nullptr);
  Expect(file != INVALID_HANDLE_VALUE, "the test has to make a file");
  CloseHandle(file);
  SetEnvironmentVariableW(L"NULL9_TEST_PRIVATE", L"yes");

  WSADATA about;
  Expect(WSAStartup(MAKEWORD(2, 2), &about) == 0, "the network has to start");
  const SOCKET listener = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
  sockaddr_in address = {};
  address.sin_family = AF_INET;
  address.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
  int length = sizeof(address);
  bind(listener, reinterpret_cast<const sockaddr*>(&address), sizeof(address));
  listen(listener, 4);
  getsockname(listener, reinterpret_cast<sockaddr*>(&address), &length);
  goals.port = ntohs(address.sin_port);

  const uint32_t outside = FindHoles(goals);
  // Whoever checks only that nothing works could have a check that never works.
  Expect(outside == 127, "the test itself has to reach everything");
  if (const auto stream = MustStart(own_path, L"look")) {
    View view;
    const Answer answer =
        stream->Decode(reinterpret_cast<const uint8_t*>(&goals), sizeof(goals), &view);
    if (Expect(answer == Answer::kDone, "the locked program has to answer")) {
      uint32_t holes = 0;
      std::memcpy(&holes, view.y, sizeof(holes));
      std::printf("  outside, a program reaches 0x%02X. Locked in, it reaches 0x%02X\n", outside,
                  holes);
      Expect(holes == 0, "the locked program must reach nothing");
    }
  }
  closesocket(listener);
  DeleteFileW(goals.file);
  DeleteFileW(goals.new_file);
}

void CheckBadPrograms() {
  const uint8_t frame[] = {0, 0, 0, 1, 0x67};
  for (const wchar_t* role : {L"crash", L"hang", L"wide", L"high", L"empty", L"nonsense"}) {
    const auto stream = MustStart(own_path, role);
    if (!stream) continue;
    const uint32_t program = stream->program();
    View view;
    const Answer answer = stream->Decode(frame, sizeof(frame), &view);
    std::printf("  a program that does \"%ls\": %s\n", role, stream->failure().c_str());
    Expect(answer == Answer::kFailed && view.y == nullptr, "a bad program has to count as failed");
    Expect(HasEnded(program), "a bad program has to end");
    Expect(stream->Decode(frame, sizeof(frame), &view) == Answer::kFailed,
           "a stream that failed has to stay so");
  }
  std::string failure;
  Expect(!StartStream(folder + L"\\not-there.exe", &failure), "a missing program must not start");
  std::printf("  a program that is not there: %s\n", failure.c_str());
}

// The program has to end when the app crashes.
void CheckCrashOfTheApp() {
  std::wstring command = L"\"" + own_path + L"\" hold";
  HANDLE read = nullptr;
  HANDLE write = nullptr;
  SECURITY_ATTRIBUTES inherit = {sizeof(inherit), nullptr, TRUE};
  CreatePipe(&read, &write, &inherit, 0);
  STARTUPINFOW start = {};
  start.cb = sizeof(start);
  start.dwFlags = STARTF_USESTDHANDLES;
  start.hStdOutput = write;
  PROCESS_INFORMATION started = {};
  const bool has_started = CreateProcessW(own_path.c_str(), command.data(), nullptr, nullptr,
                                          TRUE, 0, nullptr, nullptr, &start, &started);
  CloseHandle(write);
  uint32_t program = 0;
  DWORD count = 0;
  if (Expect(has_started, "a second copy of the test has to start")) {
    ReadFile(read, &program, sizeof(program), &count, nullptr);
    TerminateProcess(started.hProcess, 1);
    CloseHandle(started.hThread);
    CloseHandle(started.hProcess);
  }
  CloseHandle(read);
  Expect(count == sizeof(program) && program != 0, "the second copy has to start a program");
  Expect(HasEnded(program), "the program has to end when the app crashes");
}

int Hold() {
  std::string failure;
  const auto stream = StartStream(own_path, &failure, L"hang");
  const uint32_t program = stream ? stream->program() : 0;
  DWORD count = 0;
  WriteFile(GetStdHandle(STD_OUTPUT_HANDLE), &program, sizeof(program), &count, nullptr);
  Sleep(10'000);
  return 0;
}

int64_t ProcessorMicroseconds(HANDLE process) {
  FILETIME created, ended, kernel, user;
  if (!GetProcessTimes(process, &created, &ended, &kernel, &user)) return 0;
  const auto ticks = [](FILETIME time) {
    return static_cast<int64_t>(time.dwHighDateTime) << 32 | time.dwLowDateTime;
  };
  return (ticks(kernel) + ticks(user)) / 10;
}

// Decodes in real time for some seconds, as when somebody watches.
void Measure(const Test& test, const std::wstring& how) {
  constexpr int kSeconds = 4;
  std::string failure;
  const auto opening = Clock::now();
  const auto stream = StartStream(decode_path, &failure, how);
  if (!Expect(stream != nullptr, "the program has to start")) return;
  const auto opened = std::chrono::duration<double, std::milli>(Clock::now() - opening).count();
  const HANDLE program =
      OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, stream->program());
  hw_share::VideoPart video(stream->program());
  const int rate = test.wanted.frame_rate;
  std::vector<double> took;
  const auto start = Clock::now();
  const int64_t before =
      ProcessorMicroseconds(program) + ProcessorMicroseconds(GetCurrentProcess());
  for (int i = 0; i < rate * kSeconds; ++i) {
    std::this_thread::sleep_until(start + std::chrono::microseconds(1'000'000LL * i / rate));
    const Frame& frame = test.frames[static_cast<size_t>(i) % test.frames.size()];
    View view;
    const auto begin = Clock::now();
    if (!Expect(stream->Decode(frame.data.data(), frame.data.size(), &view) == Answer::kDone,
                "every frame has to give a picture")) {
      break;
    }
    took.push_back(std::chrono::duration<double, std::milli>(Clock::now() - begin).count());
  }
  const double seconds = std::chrono::duration<double>(Clock::now() - start).count();
  const double busy = video.Busy();
  const double used = static_cast<double>(ProcessorMicroseconds(program) +
                                          ProcessorMicroseconds(GetCurrentProcess()) - before) /
                      1e6;
  if (program) CloseHandle(program);
  if (took.empty()) return;
  std::sort(took.begin(), took.end());
  const auto at = [&](double part) {
    return took[static_cast<size_t>(part * static_cast<double>(took.size() - 1))];
  };
  std::printf("  %-9ls %dx%d at %d: %.1f pictures a second, processor %.0f%% of one core, "
              "%.1f ms a picture (slowest 1%%: %.1f), %.0f ms to start",
              how.c_str(), test.wanted.width, test.wanted.height, rate,
              static_cast<double>(took.size()) / seconds, used / seconds * 100, at(0.5), at(0.99),
              opened);
  if (busy >= 0) {
    std::printf(", video part of the card %.0f%% busy\n", busy);
  } else {
    std::printf(", video part of the card not used\n");
  }
  std::fflush(stdout);
  if (how != hw_watch::kH264 && how != hw_watch::kH265) return;
  Expect(busy > 0, "Windows has to see the card's video part at work");
  Expect(static_cast<double>(took.size()) / seconds > rate * 0.95,
         "the card has to keep up");
}

// Runs one part of the test, and goes on with the next if it fails.
template <typename Part>
void Try(const char* what, Part part) {
  std::printf("%s\n", what);
  try {
    part();
  } catch (const Failure& failure) {
    ++problems;
    std::printf("  WRONG: failed at \"%s\" with 0x%08lX\n", failure.where,
                static_cast<unsigned long>(failure.code));
  }
  std::fflush(stdout);
}

// The encoders on this computer's cards, or else Windows' own.
std::vector<Maker> FindMakers() {
  std::vector<Maker> makers;
  ComPtr<IDXGIFactory1> factory;
  Check(CreateDXGIFactory1(IID_PPV_ARGS(&factory)), "CreateDXGIFactory1");
  ComPtr<IDXGIAdapter1> adapter;
  constexpr Wanted kTrial = {1920, 1080, 60, 12000};
  for (UINT i = 0; factory->EnumAdapters1(i, adapter.ReleaseAndGetAddressOf()) == S_OK; ++i) {
    DXGI_ADAPTER_DESC1 about;
    Check(adapter->GetDesc1(&about), "GetDesc1");
    constexpr UINT kMicrosoft = 0x1414;
    if (about.Flags & DXGI_ADAPTER_FLAG_SOFTWARE || about.VendorId == kMicrosoft) continue;
    std::printf("Graphics card: %ls\n", about.Description);
    const Maker ways[] = {
        {"NVENC", adapter,
         [](ID3D11Device* device, const Wanted& wanted) {
           Failure failure = {};
           return hw_share::OpenNvenc(device, wanted, hw_share::kBestPreset, &failure);
         }},
        {"Windows' way to the encoder", adapter,
         [](ID3D11Device* device, const Wanted& wanted) {
           Failure failure = {};
           return hw_share::OpenMediaFoundation(device, wanted, &failure);
         }},
    };
    for (const Maker& maker : ways) {
      try {
        if (maker.open(MakeDevice(adapter.Get()).Get(), kTrial)) makers.push_back(maker);
      } catch (const Failure&) {
        // Not here.
      }
    }
  }
  makers.push_back({"Windows' encoder on the processor", nullptr,
                    [](ID3D11Device* device, const Wanted& wanted) {
                      return hw_share::OpenOnProcessor(device, wanted);
                    }});
  return makers;
}

// Needs a graphics card, as Windows has no other decoder for it.
void CheckH265(const std::vector<Maker>& makers) {
  std::string failure;
  if (!StartStream(decode_path, &failure, hw_watch::kH265)) {
    std::printf("  No graphics card here can decode it: %s\n", failure.c_str());
    return;
  }
  const std::wstring before = std::exchange(mode, hw_watch::kH265);
  const auto wanted = [](int width, int height, int kbps) {
    Wanted made = {width, height, 60, kbps};
    made.format = hw_share::Format::kH265;
    return made;
  };
  bool has_encoder = false;
  for (const Maker& maker : makers) {
    if (!maker.adapter) continue;
    Try(maker.name, [&] {
      const Wanted full = wanted(1920, 1080, 12000);
      try {
        if (!maker.open(MakeDevice(maker.adapter.Get()).Get(), full)) return;
      } catch (const Failure&) {
        std::printf("  can't make it\n");
        return;
      }
      has_encoder = true;
      const Test first = Encode(maker, full, 30);
      hw_share::PrintParts(first.frames, hw_share::Format::kH265);
      CheckOrder(first, Encode(maker, wanted(1366, 766, 8000), 12));
      CheckDamage(first);
      for (const Wanted& large : {wanted(2560, 1440, 20000), wanted(3840, 2160, 40000)}) {
        const Test test = Encode(maker, large, 30);
        if (const auto stream = MustStart()) CheckPictures(stream.get(), test);
        Measure(test, hw_watch::kH265);
      }
    });
  }
  mode = before;
  if (!has_encoder) std::printf("  No encoder here makes it, so nobody tried the decoder.\n");
}

int Run() {
  Check(CoInitializeEx(nullptr, COINIT_MULTITHREADED), "CoInitializeEx");
  timeBeginPeriod(1);

  std::string failure;
  if (!StartStream(decode_path, &failure)) {
    std::printf("No graphics card here can decode: %s\n", failure.c_str());
    std::printf("So Windows' decoder on the processor stands in for it.\n");
    mode = L"processor";
  }
  const bool is_on_card = mode == L"card";
  const auto makers = FindMakers();

  Try("The walls around the program", CheckWalls);
  Try("Programs that break", CheckBadPrograms);
  Try("A crash of the app", CheckCrashOfTheApp);

  const Wanted full = {1920, 1080, 60, 12000};
  for (const Maker& maker : makers) {
    Try(maker.name, [&] {
      const Test first = Encode(maker, full, 30);
      // Its width is no multiple of 16, and its height neither.
      const Test second = Encode(maker, {1366, 766, 60, 8000}, 12);
      CheckOrder(first, second);
      CheckDamage(first);
      if (!is_on_card) return;
      for (const Wanted& wanted : {Wanted{2560, 1440, 60, 20000}, Wanted{3840, 2160, 60, 40000}}) {
        const Test large = Encode(maker, wanted, 30);
        if (const auto stream = MustStart()) CheckPictures(stream.get(), large);
      }
    });
  }

  Try("H.265", [&] { CheckH265(makers); });

  Try("The switch", [&] { CheckSwitch(Encode(makers.front(), full, 2)); });

  Try("What it takes to watch", [&] {
    const Maker& maker = makers.front();
    std::vector<Wanted> sizes = {full};
    if (is_on_card) {
      sizes.push_back({2560, 1440, 60, 20000});
      sizes.push_back({3840, 2160, 60, 40000});
    }
    for (const Wanted& wanted : sizes) {
      const Test test = Encode(maker, wanted, 60);
      if (is_on_card) Measure(test, L"card");
      // For comparison.
      Measure(test, L"processor");
    }
  });

  if (problems) {
    std::printf("%d things are wrong.\n", problems);
  } else if (is_on_card) {
    std::printf("Everything is right. The graphics card decodes.\n");
  } else {
    std::printf("Everything is right, but no graphics card was tested.\n");
  }
  return problems ? 1 : 0;
}

}  // namespace

int wmain(int count, wchar_t** arguments) {
  hw_watch::Inside inside = {};
  std::wstring role;
  if (hw_watch::Enter(count, arguments, &inside, &role)) return RunInside(inside, role);

  wchar_t path[MAX_PATH];
  GetModuleFileNameW(nullptr, path, MAX_PATH);
  own_path = path;
  folder = own_path.substr(0, own_path.find_last_of(L'\\'));
  decode_path = folder + L"\\null9-decode.exe";
  if (count == 2 && std::wstring(arguments[1]) == L"hold") return Hold();
  try {
    return Run();
  } catch (const Failure& failure) {
    std::printf("Failed at \"%s\" with 0x%08lX\n", failure.where,
                static_cast<unsigned long>(failure.code));
    return 1;
  }
}
