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
#include <atomic>
#include <chrono>
#include <cmath>
#include <cstdarg>
#include <cstdio>
#include <cstring>
#include <functional>
#include <memory>
#include <random>
#include <string>
#include <thread>
#include <utility>
#include <vector>

#include "../av1_frames/av1_frames.h"
#include "card.h"
#include "encoder.h"
#include "failure.h"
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

// What the test does right now, to say so if a driver crashes or never answers.
char step[200] = "starting";
std::atomic<int64_t> step_began{0};

int64_t Seconds() {
  return std::chrono::duration_cast<std::chrono::seconds>(Clock::now().time_since_epoch()).count();
}

void Step(const char* format, ...) {
  va_list values;
  va_start(values, format);
  std::vsnprintf(step, sizeof(step), format, values);
  va_end(values);
  step_began = Seconds();
}

// This program and null9-decode.exe, which has to be in the same folder.
std::wstring own_path;
std::wstring decode_path;
std::wstring folder;

// What the checks use: the graphics card, or the processor where there is none.
std::wstring mode = L"card";

// False if whoever started the test says that this account has no network, as on a person's
// computer with tests/graphics-card/.
bool has_network = true;
constexpr wchar_t kWithoutNetwork[] = L"without-network";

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

// A game beside a page of text: a landscape of leaves and rocks that turns and comes closer, so
// that no part of it is ever just moved, and small letters that scroll.
class BusyScene {
 public:
  BusyScene(int width, int height) : width_(width), height_(height), ground_(kSide * kSide) {
    std::mt19937 random(7);
    std::vector<float> sum(ground_.size());
    float part = 1;
    for (int cells = 8; cells <= kSide / 2; cells *= 2) {
      std::vector<float> corners(static_cast<size_t>(cells) * cells);
      for (float& corner : corners) corner = static_cast<float>(random() % 1024) / 1023 - 0.5f;
      const auto at = [&](int x, int y) {
        return corners[static_cast<size_t>(y % cells) * cells + x % cells];
      };
      const int spacing = kSide / cells;
      for (int y = 0; y < kSide; ++y) {
        const float down = static_cast<float>(y % spacing) / static_cast<float>(spacing);
        for (int x = 0; x < kSide; ++x) {
          const float right = static_cast<float>(x % spacing) / static_cast<float>(spacing);
          const int column = x / spacing;
          const int row = y / spacing;
          const float above = at(column, row) * (1 - right) + at(column + 1, row) * right;
          const float below = at(column, row + 1) * (1 - right) + at(column + 1, row + 1) * right;
          sum[static_cast<size_t>(y) * kSide + x] += part * (above * (1 - down) + below * down);
        }
      }
      part *= 0.85f;
    }
    for (size_t i = 0; i < sum.size(); ++i) {
      ground_[i] = std::clamp(126 + sum[i] * 90, 16.0f, 235.0f);
    }
  }

  Picture Draw(int frame) const {
    Picture picture = {width_, height_, {}};
    picture.data.resize(static_cast<size_t>(width_) * height_ * 3 / 2);
    // The same part of the landscape in every size.
    const float closer = 1080.0f / static_cast<float>(height_) *
                         (1.2f - 0.006f * static_cast<float>(frame));
    const float turn = 0.006f * static_cast<float>(frame);
    const float across = std::cos(turn) * closer;
    const float down = std::sin(turn) * closer;
    const auto ground = [&](int x, int y) {
      const float right = static_cast<float>(x - width_ * 3 / 4);
      const float below = static_cast<float>(y - height_ / 2);
      const float i = right * across - below * down + 4000;
      const float j = right * down + below * across + 4000;
      const auto passed = static_cast<float>(frame);
      // Leaves that go by in front of it.
      const float leaf = Ground(i * 1.3f - 9.1f * passed, j * 1.3f + 6.4f * passed);
      return leaf > 150 ? leaf : Ground(i + 5.3f * passed, j + 2.7f * passed);
    };
    uint8_t* at = picture.data.data();
    for (int y = 0; y < height_; ++y) {
      const auto line = static_cast<uint32_t>(y + frame * 3) / 3;
      for (int x = 0; x < width_; ++x) {
        if (x < width_ / 2) {
          const bool is_ink = line / 7 % 2 == 0 && Mix(static_cast<uint32_t>(x) / 2, line) % 9 < 4;
          *at++ = is_ink ? 38 : 224;
        } else {
          *at++ = static_cast<uint8_t>(ground(x, y));
        }
      }
    }
    for (int y = 0; y < height_; y += 2) {
      for (int x = 0; x < width_; x += 2) {
        const float color = x < width_ / 2 ? 0 : (ground(x, y) - 126) / 4;
        *at++ = static_cast<uint8_t>(128 - color);
        *at++ = static_cast<uint8_t>(128 + color / 2);
      }
    }
    return picture;
  }

 private:
  static constexpr int kSide = 2048;

  static uint32_t Mix(uint32_t x, uint32_t y) {
    uint32_t mixed = x * 374761393u + y * 668265263u;
    mixed = (mixed ^ mixed >> 13) * 1274126177u;
    return mixed ^ mixed >> 16;
  }

  // Between four points. Both have to be above 0.
  float Ground(float x, float y) const {
    const auto column = static_cast<size_t>(x);
    const auto row = static_cast<size_t>(y);
    const float right = x - static_cast<float>(column);
    const float below = y - static_cast<float>(row);
    const auto at = [&](size_t i, size_t j) { return ground_[j % kSide * kSide + i % kSide]; };
    return (at(column, row) * (1 - right) + at(column + 1, row) * right) * (1 - below) +
           (at(column, row + 1) * (1 - right) + at(column + 1, row + 1) * right) * below;
  }

  const int width_;
  const int height_;
  std::vector<float> ground_;
};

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

// Never gives nullptr. It throws the reason instead.
using Open = std::function<std::unique_ptr<Encoder>(ID3D11Device*, const Wanted&)>;

// Through a texture that the processor can write, because then the driver says how long its
// rows are.
class Upload {
 public:
  Upload(ID3D11Device* device, int width, int height) {
    device->GetImmediateContext(&context_);
    const CD3D11_TEXTURE2D_DESC about(DXGI_FORMAT_NV12, static_cast<UINT>(width),
                                      static_cast<UINT>(height), 1, 1, 0, D3D11_USAGE_STAGING,
                                      D3D11_CPU_ACCESS_WRITE);
    Check(device->CreateTexture2D(&about, nullptr, &texture_), "a texture to write");
  }

  void Put(const Picture& picture, ID3D11Texture2D* target) {
    D3D11_MAPPED_SUBRESOURCE rows = {};
    Check(context_->Map(texture_.Get(), 0, D3D11_MAP_WRITE, 0, &rows), "Map");
    const auto width = static_cast<size_t>(picture.width);
    for (int y = 0; y < picture.height * 3 / 2; ++y) {
      std::memcpy(static_cast<uint8_t*>(rows.pData) + static_cast<size_t>(y) * rows.RowPitch,
                  picture.data.data() + static_cast<size_t>(y) * width, width);
    }
    context_->Unmap(texture_.Get(), 0);
    context_->CopySubresourceRegion(target, 0, 0, 0, 0, texture_.Get(), 0, nullptr);
  }

 private:
  ComPtr<ID3D11DeviceContext> context_;
  ComPtr<ID3D11Texture2D> texture_;
};

// An encoder as shares use it.
struct Maker {
  std::string name;
  ComPtr<IDXGIAdapter1> adapter;
  Open open;
};

// Shares pass on only these parts of a frame. See rebuild.rs in app/share_part/.
std::vector<uint8_t> AsShared(const std::vector<uint8_t>& frame) {
  std::vector<uint8_t> rest;
  for (const hw_share::Av1Part& part : hw_share::Av1Parts(frame)) {
    if (part.kind != null9::av1::kSequenceHeader && part.kind != null9::av1::kFrameHeader &&
        part.kind != null9::av1::kTileGroup && part.kind != null9::av1::kFrame) {
      continue;
    }
    rest.insert(rest.end(), frame.begin() + static_cast<std::ptrdiff_t>(part.start),
                frame.begin() + static_cast<std::ptrdiff_t>(part.end));
  }
  return rest;
}

// The app that shares gives up AV1 that the gate of viewers refuses, and goes on with H.264. So
// the card never gets any, and its filter needs not take it.
bool IsShared(const Test& test) {
  null9::Gate gate;
  for (const Frame& frame : test.frames) {
    if (gate.Pass({frame.data.data(), frame.data.size()})) continue;
    std::printf("  not tried: no share uses this AV1, because viewers refuse it\n");
    return false;
  }
  return true;
}

// Without `pictures`, it draws them itself.
Test Encode(const Maker& maker, const Wanted& wanted, int count,
            const std::vector<Picture>* pictures = nullptr) {
  const char* const format = NameOf(wanted.format);
  Step("opening the %s encoder for %dx%d", format, wanted.width, wanted.height);
  const auto device = MakeDevice(maker.adapter.Get());
  Upload upload(device.Get(), wanted.width, wanted.height);
  const auto encoder = maker.open(device.Get(), wanted);
  Test test = {wanted, {}};
  Frame frame;
  for (int i = 0; i < count; ++i) {
    Step("encoding %s, picture %d of %dx%d", format, i, wanted.width, wanted.height);
    ID3D11Texture2D* target = nullptr;
    for (int attempt = 0; attempt < 500 && !target; ++attempt) {
      while (encoder->Take(&frame, {})) test.frames.push_back(std::move(frame));
      target = encoder->Target();
      if (!target) Sleep(2);
    }
    if (!target) throw Failure{E_FAIL, "the encoder stopped taking pictures"};
    upload.Put(pictures ? (*pictures)[static_cast<size_t>(i)]
                        : Draw(wanted.width, wanted.height, i),
               target);
    // As when somebody new begins to watch in the middle.
    encoder->Send(1'000'000LL * i / wanted.frame_rate, i == 0 || (i == count / 2 && !pictures));
  }
  const auto until = Clock::now() + std::chrono::seconds(5);
  while (test.frames.size() < static_cast<size_t>(count) && Clock::now() < until) {
    if (encoder->Take(&frame, milliseconds(2))) test.frames.push_back(std::move(frame));
  }
  if (test.frames.size() != static_cast<size_t>(count)) {
    throw Failure{E_FAIL, "the encoder left out frames"};
  }
  if (wanted.format == hw_share::Format::kAv1) {
    for (Frame& made : test.frames) made.data = AsShared(made.data);
  }
  Step("closing the %s encoder for %dx%d", format, wanted.width, wanted.height);
  return test;
}

// A window can have any even size. If an encoder refuses the first of these, that is wrong, but
// the rest of the test goes on with another.
Test EncodeUneven(const Maker& maker, hw_share::Format format) {
  Failure last = {};
  // Neither length of the first is a multiple of 4 or 16.
  constexpr int kLengths[][2] = {{1366, 766}, {1366, 768}, {1360, 766}, {1360, 768}, {1280, 720}};
  for (const auto& [width, height] : kLengths) {
    Wanted wanted = {width, height, 60, 8000};
    wanted.format = format;
    try {
      return Encode(maker, wanted, 12);
    } catch (const Failure& failure) {
      last = failure;
      ++problems;
      std::printf("  WRONG: %dx%d failed at \"%s\" with 0x%08lX\n", width, height, failure.where,
                  static_cast<unsigned long>(failure.code));
    }
  }
  throw last;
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
  std::string each;
  for (size_t i = 0; i < test.frames.size(); ++i) {
    Step("decoding frame %zu of %dx%d", i, test.wanted.width, test.wanted.height);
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
    const double likeness = Likeness(original, view);
    worst = std::min(worst, likeness);
    char text[40];
    std::snprintf(text, sizeof(text), " %.1f (%zu)", likeness, (frame.data.size() + 512) / 1024);
    each += text;
  }
  std::printf("  %dx%d: %zu pictures, the worst is %.1f dB like its original\n",
              test.wanted.width, test.wanted.height, test.frames.size(), worst);
  // A key frame may use few bits for its size, and the next pictures make up for it.
  std::printf("    each, with its KB:%s\n", each.c_str());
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

  // The test itself ends at the first frame of this, as a program does when its driver breaks.
  for (int i = 0; i < 3; ++i) {
    const auto bad = hw_watch::OpenOnCard(own_path, hw_watch::kAv1);
    Expect(bad && decode(bad.get()) == Answer::kFailed, "the bad program has to fail for AV1");
  }
  Expect(!hw_watch::OpenOnCard(own_path, hw_watch::kAv1),
         "a card that fails at AV1 has to be left alone with it");
  Expect(hw_watch::OpenOnCard(decode_path, mode) != nullptr,
         "a card that fails at AV1 has to stay for the other formats");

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
// there is always an answer.
//
// This happens without the walls, because each refused frame ends its program. Starting it
// again a hundred times in a row could look suspicious to Windows' virus protection.
void CheckDamage(const Test& test) {
  std::mt19937 random(9);
  int pictures = 0;
  int waited = 0;
  int refused = 0;
  int failed = 0;
  milliseconds longest{};
  const auto shared = std::make_unique<hw_watch::Shared>();
  std::unique_ptr<hw_watch::Viewer> viewer;
  // One that is refused at the very beginning of a stream.
  std::vector<uint8_t> bad;
  Step("decoding damaged frames");
  const auto until = Clock::now() + std::chrono::seconds(10);
  for (int round = 0; round < 40 && Clock::now() < until; ++round) {
    for (size_t i = 0; i < std::min<size_t>(test.frames.size(), 12); ++i) {
      const bool is_new = !viewer;
      if (is_new) viewer = hw_watch::OpenViewer(mode);
      std::vector<uint8_t> data = test.frames[i].data;
      if (i > 0 || round % 4 == 0) {
        for (int times = 1 + static_cast<int>(random() % 8); times > 0; --times) {
          // Often near the beginning, where the headers are.
          const size_t range = random() % 2 ? data.size() : std::min<size_t>(data.size(), 64);
          data[random() % range] ^= 1u << random() % 8;
        }
      }
      shared->frame_size = static_cast<uint32_t>(data.size());
      std::memcpy(shared->frame, data.data(), data.size());
      const auto start = Clock::now();
      try {
        viewer->Respond(shared.get());
        switch (static_cast<hw_watch::Reply>(shared->reply)) {
          case hw_watch::Reply::kDone:
            ++pictures;
            break;
          case hw_watch::Reply::kNeedsKeyFrame:
            ++waited;
            break;
          default:
            ++refused;
            viewer.reset();
            if (is_new && bad.empty()) bad = std::move(data);
        }
      } catch (const hw_watch::Failure&) {
        ++failed;
        viewer.reset();
      }
      longest = std::max(longest, std::chrono::duration_cast<milliseconds>(Clock::now() - start));
    }
  }
  std::printf("  damaged frames: %d gave a picture, %d waited for a key frame, %d were refused, "
              "%d failed. At most %lld ms for an answer\n",
              pictures, waited, refused, failed, static_cast<long long>(longest.count()));
  Expect(longest < milliseconds(3000), "every answer has to come in time");
  if (!Expect(!bad.empty(), "some of the damage has to be refused")) return;
  if (const auto stream = MustStart()) {
    const uint32_t program = stream->program();
    View view;
    Expect(stream->Decode(bad.data(), bad.size(), &view) == Answer::kUnfit,
           "the program has to refuse the same");
    Expect(HasEnded(program), "the program has to end with its stream");
  }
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
  if (has_network) {
    Expect(outside == 127, "the test itself has to reach everything");
  } else {
    std::printf("  This account has no network, so this can't show that the walls stop it.\n");
    Expect(outside == (127 & ~kReachesTheNetwork),
           "the test itself has to reach everything but the network");
  }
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
  Step("decoding %dx%d in real time", test.wanted.width, test.wanted.height);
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
  if (how == L"processor") return;
  Expect(busy > 0, "Windows has to see the card's video part at work");
  Expect(static_cast<double>(took.size()) / seconds > rate * 0.95,
         "the card has to keep up");
}

void Print(const Failure& failure) {
  std::printf("  WRONG: failed at \"%s\" with 0x%08lX\n", failure.where,
              static_cast<unsigned long>(failure.code));
}

// Whether it can encode this at all. It says why not.
bool IsThere(const Maker& maker, const Wanted& wanted) {
  Step("trying the encoder");
  try {
    maker.open(MakeDevice(maker.adapter.Get()).Get(), wanted);
    return true;
  } catch (const Failure& failure) {
    std::printf("  not here (\"%s\", 0x%08lX)\n", failure.where,
                static_cast<unsigned long>(failure.code));
    return false;
  }
}

template <typename Function>
Open MustOpen(Function open) {
  return [open](ID3D11Device* device, const Wanted& wanted) {
    Failure failure = {};
    auto encoder = open(device, wanted, &failure);
    if (!encoder) throw failure.code ? failure : Failure{E_FAIL, "no such encoder"};
    return encoder;
  };
}

// The ways to an encoder that this computer may have. The last is always there.
std::vector<Maker> ListMakers() {
  std::vector<Maker> makers;
  ComPtr<IDXGIFactory1> factory;
  Check(CreateDXGIFactory1(IID_PPV_ARGS(&factory)), "CreateDXGIFactory1");
  ComPtr<IDXGIAdapter1> adapter;
  for (UINT i = 0; factory->EnumAdapters1(i, adapter.ReleaseAndGetAddressOf()) == S_OK; ++i) {
    DXGI_ADAPTER_DESC1 about;
    Check(adapter->GetDesc1(&about), "GetDesc1");
    constexpr UINT kMicrosoft = 0x1414;
    if (about.Flags & DXGI_ADAPTER_FLAG_SOFTWARE || about.VendorId == kMicrosoft) continue;
    char card[256] = {};
    WideCharToMultiByte(CP_UTF8, 0, about.Description, -1, card, sizeof(card) - 1, nullptr,
                        nullptr);
    constexpr UINT kNvidia = 0x10DE;
    if (about.VendorId == kNvidia) {
      makers.push_back({std::string("NVENC on ") + card, adapter,
                        MustOpen([](ID3D11Device* device, const Wanted& wanted, Failure* failure) {
                          return hw_share::OpenNvenc(device, wanted, hw_share::kBestPreset,
                                                     failure);
                        })});
    }
    makers.push_back({std::string("Windows' way to ") + card, adapter,
                      MustOpen(hw_share::OpenMediaFoundation)});
  }
  makers.push_back({"Windows' encoder on the processor", nullptr, hw_share::OpenOnProcessor});
  return makers;
}

constexpr Wanted kFull = {1920, 1080, 60, 12000};

const Maker& FirstThatWorks(const std::vector<Maker>& makers) {
  for (const Maker& maker : makers) {
    if (IsThere(maker, kFull)) return maker;
  }
  throw Failure{E_FAIL, "no encoder"};
}

void CheckH264(const Maker& maker) {
  if (!IsThere(maker, kFull)) {
    Expect(maker.adapter != nullptr, "Windows' own encoder has to be there");
    return;
  }
  const Test first = Encode(maker, kFull, 30);
  CheckOrder(first, EncodeUneven(maker, hw_share::Format::kH264));
  CheckDamage(first);
  if (mode != hw_watch::kH264) return;
  for (const Wanted& wanted : {Wanted{2560, 1440, 60, 20000}, Wanted{3840, 2160, 60, 40000}}) {
    const Test large = Encode(maker, wanted, 30);
    if (const auto stream = MustStart()) CheckPictures(stream.get(), large);
  }
}

// Needs a graphics card, as Windows has no other decoder for these formats.
void CheckNewer(const Maker& maker, hw_share::Format format) {
  const wchar_t* const on_card =
      format == hw_share::Format::kAv1 ? hw_watch::kAv1 : hw_watch::kH265;
  std::string failure;
  if (!StartStream(decode_path, &failure, on_card)) {
    std::printf("  No graphics card here can decode it: %s\n", failure.c_str());
    return;
  }
  mode = on_card;
  const auto wanted = [format](int width, int height, int kbps) {
    Wanted made = {width, height, 60, kbps};
    made.format = format;
    return made;
  };
  const Wanted full = wanted(1920, 1080, 12000);
  if (!IsThere(maker, full)) return;
  const Test first = Encode(maker, full, 30);
  hw_share::PrintParts(first.frames, format);
  if (format == hw_share::Format::kAv1 && !IsShared(first)) return;
  CheckOrder(first, EncodeUneven(maker, format));
  CheckDamage(first);
  for (const Wanted& large : {wanted(2560, 1440, 20000), wanted(3840, 2160, 40000)}) {
    const Test test = Encode(maker, large, 30);
    if (const auto stream = MustStart()) CheckPictures(stream.get(), test);
    Measure(test, on_card);
  }
}

// How alike the brightness of two pictures is on the left half or the right one, in decibels.
double HalfLikeness(const Picture& a, const View& b, bool is_right) {
  const int half = a.width / 2;
  double sum = 0;
  for (int y = 0; y < a.height; ++y) {
    const uint8_t* const row =
        a.data.data() + static_cast<size_t>(y) * a.width + (is_right ? half : 0);
    const uint8_t* const other = b.y + static_cast<size_t>(y) * b.stride + (is_right ? half : 0);
    int64_t here = 0;
    for (int x = 0; x < half; ++x) {
      const int difference = row[x] - other[x];
      here += difference * difference;
    }
    sum += static_cast<double>(here);
  }
  if (sum == 0) return 99;
  return 10 * std::log10(255.0 * 255.0 * half * a.height / sum);
}

// How few bits AV1 needs to look as good as H.264 does with all that a share may take. It only
// measures, so no answer is wrong.
void CompareBitrates(const Maker& maker) {
  std::string failure;
  if (!StartStream(decode_path, &failure, hw_watch::kAv1)) {
    std::printf("  No graphics card here can decode it: %s\n", failure.c_str());
    return;
  }
  Wanted newer = kFull;
  newer.format = hw_share::Format::kAv1;
  if (!IsThere(maker, kFull) || !IsThere(maker, newer)) return;
  if (!IsShared(Encode(maker, newer, 2))) return;
  constexpr int kPictures = 30;
  // Before this one, the first key frame still shows.
  constexpr int kSettled = 12;
  struct Looks {
    double text;
    double landscape;
  };
  const auto look = [&](const Wanted& wanted, const std::vector<Picture>& pictures) {
    const Test test = Encode(maker, wanted, kPictures, &pictures);
    const bool is_av1 = wanted.format == hw_share::Format::kAv1;
    const auto stream = MustStart(decode_path, is_av1 ? hw_watch::kAv1 : hw_watch::kH264);
    if (!stream) throw Failure{E_FAIL, "starting the decoder"};
    Looks looks = {};
    size_t bytes = 0;
    for (int i = 0; i < kPictures; ++i) {
      Step("comparing picture %d of %dx%d", i, wanted.width, wanted.height);
      const Frame& frame = test.frames[static_cast<size_t>(i)];
      View view;
      if (stream->Decode(frame.data.data(), frame.data.size(), &view) != Answer::kDone ||
          view.width != wanted.width || view.height != wanted.height) {
        throw Failure{E_FAIL, "decoding for the comparison"};
      }
      if (i < kSettled) continue;
      const Picture& picture = pictures[static_cast<size_t>(i)];
      looks.text += HalfLikeness(picture, view, false) / (kPictures - kSettled);
      looks.landscape += HalfLikeness(picture, view, true) / (kPictures - kSettled);
      bytes += frame.data.size();
    }
    std::printf("  %-5s %dx%d at %d kbps: text %.1f dB, landscape %.1f dB, used %.0f kbps\n",
                NameOf(wanted.format), wanted.width, wanted.height, wanted.kbps, looks.text,
                looks.landscape,
                static_cast<double>(bytes) * 8 * wanted.frame_rate / (kPictures - kSettled) / 1000);
    std::fflush(stdout);
    return looks;
  };
  // As shareBitrate in app/lib/call/share_support.dart has it.
  for (const Wanted& full : {Wanted{1920, 1080, 60, 16000}, Wanted{2560, 1440, 60, 28444},
                             Wanted{3840, 2160, 60, 40000}}) {
    Step("drawing for %dx%d", full.width, full.height);
    const BusyScene scene(full.width, full.height);
    std::vector<Picture> pictures;
    for (int i = 0; i < kPictures; ++i) {
      Step("drawing picture %d of %dx%d", i, full.width, full.height);
      pictures.push_back(scene.Draw(i));
    }
    const Looks before = look(full, pictures);
    int least = 0;
    for (const int percent : {100, 80, 70, 60, 50}) {
      Wanted wanted = full;
      wanted.format = hw_share::Format::kAv1;
      wanted.kbps = full.kbps / 100 * percent;
      const Looks looks = look(wanted, pictures);
      if (looks.text >= before.text && looks.landscape >= before.landscape) least = percent;
    }
    if (least) {
      std::printf("  %dx%d: AV1 is at least as good with %d%% of the bits\n", full.width,
                  full.height, least);
    } else {
      std::printf("  %dx%d: AV1 is not as good in everything\n", full.width, full.height);
    }
  }
}

void CheckLoad(const Maker& maker) {
  const bool is_on_card = mode == hw_watch::kH264;
  std::vector<Wanted> sizes = {kFull};
  if (is_on_card) {
    sizes.push_back({2560, 1440, 60, 20000});
    sizes.push_back({3840, 2160, 60, 40000});
  }
  for (const Wanted& wanted : sizes) {
    const Test test = Encode(maker, wanted, 60);
    if (is_on_card) Measure(test, hw_watch::kH264);
    // For comparison.
    Measure(test, L"processor");
  }
}

// As the app does: it asks for every encoder, and then opens one.
void CheckAgain(const std::vector<Maker>& makers) {
  std::vector<const Maker*> there;
  for (const Maker& maker : makers) {
    std::printf("  %s\n", maker.name.c_str());
    if (IsThere(maker, kFull)) there.push_back(&maker);
  }
  for (const Maker* maker : there) {
    if (IsThere(*maker, kFull)) continue;
    ++problems;
    std::printf("  WRONG: %s opened only once\n", maker->name.c_str());
  }
}

struct Part {
  std::string name;
  std::function<void()> run;
};

// The same in every copy of the test. `makers` has to outlive it.
std::vector<Part> ListParts(const std::vector<Maker>& makers) {
  std::vector<Part> parts;
  for (const Maker& maker : makers) {
    if (!maker.adapter) continue;
    for (const hw_share::Format format : {hw_share::Format::kH265, hw_share::Format::kAv1}) {
      parts.push_back({std::string(NameOf(format)) + ": " + maker.name,
                       [&maker, format] { CheckNewer(maker, format); }});
    }
  }
  for (const Maker& maker : makers) {
    parts.push_back({"H.264: " + maker.name, [&maker] { CheckH264(maker); }});
  }
  for (const Maker& maker : makers) {
    if (!maker.adapter) continue;
    parts.push_back({"How few bits AV1 needs: " + maker.name,
                     [&maker] { CompareBitrates(maker); }});
  }
  parts.push_back({"What it takes to watch",
                   [&makers] { CheckLoad(FirstThatWorks(makers)); }});
  parts.push_back({"Every encoder twice", [&makers] { CheckAgain(makers); }});
  parts.push_back({"The switch", [&makers] {
                     CheckSwitch(Encode(FirstThatWorks(makers), kFull, 2));
                   }});
  parts.push_back({"The walls around the program", CheckWalls});
  parts.push_back({"Programs that break", CheckBadPrograms});
  parts.push_back({"A crash of the app", CheckCrashOfTheApp});
  return parts;
}

// How a copy of the test ends if it got to its end. The number of problems is added.
constexpr DWORD kReachedTheEnd = 0x1000;
constexpr int kMostProblems = 0xFFF;

LONG WINAPI SayWhereItCrashed(EXCEPTION_POINTERS* about) {
  const EXCEPTION_RECORD& record = *about->ExceptionRecord;
  HMODULE module = nullptr;
  wchar_t path[MAX_PATH] = L"?";
  if (GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS |
                             GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
                         static_cast<const wchar_t*>(record.ExceptionAddress), &module)) {
    GetModuleFileNameW(module, path, MAX_PATH);
  }
  const wchar_t* const slash = std::wcsrchr(path, L'\\');
  std::printf("  crashed in %ls while %s\n", slash ? slash + 1 : path, step);
  std::fflush(stdout);
  return EXCEPTION_EXECUTE_HANDLER;
}

// One part, in a copy of the test of its own.
int RunPart(size_t number) {
  SetErrorMode(SEM_FAILCRITICALERRORS | SEM_NOGPFAULTERRORBOX);
  SetUnhandledExceptionFilter(SayWhereItCrashed);
  Step("starting");
  std::thread([] {
    constexpr int64_t kLongest = 60;
    while (Seconds() - step_began < kLongest) Sleep(500);
    std::printf("  no end after %lld seconds of %s\n", static_cast<long long>(kLongest), step);
    std::fflush(stdout);
    TerminateProcess(GetCurrentProcess(), WAIT_TIMEOUT);
  }).detach();
  try {
    const auto makers = ListMakers();
    const auto parts = ListParts(makers);
    if (number >= parts.size()) return 1;
    parts[number].run();
    Step("closing");
  } catch (const Failure& failure) {
    ++problems;
    Print(failure);
  }
  std::fflush(stdout);
  // Without the drivers' own endings, which are not what this tests.
  TerminateProcess(GetCurrentProcess(), kReachedTheEnd + std::min(problems, kMostProblems));
  return 1;
}

// So that a driver which crashes or hangs ends only its own part.
void StartPart(size_t number) {
  std::wstring command =
      L"\"" + own_path + (has_network ? L"\" part " : L"\" part-without-network ") +
      std::to_wstring(number) + L" " + mode;
  STARTUPINFOW start = {};
  start.cb = sizeof(start);
  PROCESS_INFORMATION started = {};
  if (!CreateProcessW(own_path.c_str(), command.data(), nullptr, nullptr, TRUE, 0, nullptr,
                      nullptr, &start, &started)) {
    throw Failure{HRESULT_FROM_WIN32(GetLastError()), "starting a part of the test"};
  }
  DWORD code = 0;
  WaitForSingleObject(started.hProcess, INFINITE);
  GetExitCodeProcess(started.hProcess, &code);
  CloseHandle(started.hThread);
  CloseHandle(started.hProcess);
  if (code >= kReachedTheEnd && code <= kReachedTheEnd + kMostProblems) {
    problems += static_cast<int>(code - kReachedTheEnd);
    return;
  }
  ++problems;
  std::printf("  WRONG: this part stopped with 0x%08lX\n", code);
}

int Run() {
  std::string failure;
  if (!StartStream(decode_path, &failure)) {
    std::printf("No graphics card here can decode: %s\n", failure.c_str());
    std::printf("So Windows' decoder on the processor stands in for it.\n");
    mode = L"processor";
  }
  const auto makers = ListMakers();
  const auto parts = ListParts(makers);
  for (size_t i = 0; i < parts.size(); ++i) {
    std::printf("%s\n", parts[i].name.c_str());
    std::fflush(stdout);
    StartPart(i);
    std::fflush(stdout);
  }

  if (problems) {
    std::printf("%d things are wrong.\n", problems);
  } else if (mode == hw_watch::kH264) {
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
    Check(CoInitializeEx(nullptr, COINIT_MULTITHREADED), "CoInitializeEx");
    timeBeginPeriod(1);
    const std::wstring first = count > 1 ? arguments[1] : L"";
    if (count == 4 && (first == L"part" || first == L"part-without-network")) {
      has_network = first == L"part";
      mode = arguments[3];
      return RunPart(std::wcstoul(arguments[2], nullptr, 10));
    }
    if (count > 1 && (count != 2 || first != kWithoutNetwork)) {
      std::printf("The only argument is %ls, for an account that has no network.\n",
                  kWithoutNetwork);
      return 1;
    }
    has_network = count == 1;
    return Run();
  } catch (const Failure& failure) {
    std::printf("Failed at \"%s\" with 0x%08lX\n", failure.where,
                static_cast<unsigned long>(failure.code));
    return 1;
  }
}
