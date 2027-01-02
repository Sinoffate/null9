// Compares the pictures with those of WebRTC's library, which did this on the processor, and
// measures what both ways cost. Run it on a computer with a graphics card for numbers that mean
// something. Without one, the processor stands in for the card.

#include <d3d11_4.h>
#include <windows.h>
#include <wrl/client.h>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <future>
#include <memory>
#include <string>
#include <thread>
#include <vector>

#include "card_failure.h"
#include "newest.h"
#include "rtc_video_frame.h"

using hw_show::Thread;
using libwebrtc::RTCVideoFrame;
using Microsoft::WRL::ComPtr;

namespace {

int failures = 0;

void Check(bool is_right, const std::string& what) {
  std::printf("%s  %s\n", is_right ? "ok   " : "WRONG", what.c_str());
  std::fflush(stdout);
  if (!is_right) failures++;
}

void Need(HRESULT result, const char* what) {
  if (SUCCEEDED(result)) return;
  std::printf("WRONG  %s failed: 0x%08lx\n", what, static_cast<unsigned long>(result));
  std::exit(1);
}

// A device of its own, as Flutter has one.
struct Viewer {
  ComPtr<ID3D11Device> device;
  ComPtr<ID3D11DeviceContext> context;

  explicit Viewer(IDXGIAdapter* adapter) {
    Need(D3D11CreateDevice(adapter, D3D_DRIVER_TYPE_UNKNOWN, nullptr, 0, nullptr, 0,
                           D3D11_SDK_VERSION, &device, nullptr, &context),
         "a second device");
  }

  ComPtr<ID3D11Texture2D> Open(const hw_show::Shown& shown) {
    ComPtr<ID3D11Texture2D> texture;
    Need(device->OpenSharedResource(shown.handle, IID_PPV_ARGS(&texture)), "opening a picture");
    return texture;
  }

  // As RGBA, like WebRTC's library.
  std::vector<uint8_t> Read(const hw_show::Shown& shown) {
    const auto texture = Open(shown);
    D3D11_TEXTURE2D_DESC about = {};
    texture->GetDesc(&about);
    if (static_cast<int>(about.Width) != shown.width ||
        static_cast<int>(about.Height) != shown.height) {
      return {};
    }
    about.BindFlags = about.MiscFlags = 0;
    about.Usage = D3D11_USAGE_STAGING;
    about.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
    ComPtr<ID3D11Texture2D> readable;
    Need(device->CreateTexture2D(&about, nullptr, &readable), "a readable picture");
    context->CopyResource(readable.Get(), texture.Get());
    D3D11_MAPPED_SUBRESOURCE mapped = {};
    Need(context->Map(readable.Get(), 0, D3D11_MAP_READ, 0, &mapped), "reading a picture");
    std::vector<uint8_t> pixels;
    for (UINT row = 0; row < about.Height; ++row) {
      const auto* from = static_cast<const uint8_t*>(mapped.pData) + row * mapped.RowPitch;
      for (UINT x = 0; x < about.Width; ++x, from += 4) {
        pixels.insert(pixels.end(), {from[2], from[1], from[0], from[3]});
      }
    }
    context->Unmap(readable.Get(), 0);
    return pixels;
  }
};

// Noise, so that every color comes up and a wrong place is noticed.
struct Raw {
  int width, height, stride, half_stride;
  std::vector<uint8_t> y, u, v;

  Raw(int width, int height, unsigned seed, int extra = 0)
      : width(width), height(height), stride(width + extra), half_stride((width + 1) / 2 + extra) {
    const auto fill = [&seed](std::vector<uint8_t>& plane, size_t size) {
      plane.resize(size);
      for (auto& value : plane)
        value = static_cast<uint8_t>((seed = seed * 1103515245 + 12345) >> 16);
    };
    fill(y, static_cast<size_t>(stride) * height);
    fill(u, static_cast<size_t>(half_stride) * ((height + 1) / 2));
    fill(v, static_cast<size_t>(half_stride) * ((height + 1) / 2));
  }

  hw_show::Planes planes() const {
    return {width, height, y.data(), u.data(), v.data(), stride, half_stride, half_stride};
  }

  libwebrtc::scoped_refptr<RTCVideoFrame> frame() const {
    return RTCVideoFrame::Create(width, height, y.data(), stride, u.data(), half_stride, v.data(),
                                 half_stride);
  }

  std::vector<uint8_t> AsBefore() const {
    std::vector<uint8_t> pixels(static_cast<size_t>(width) * height * 4);
    frame()->ConvertToARGB(RTCVideoFrame::Type::kABGR, pixels.data(), 0, width, height);
    return pixels;
  }
};

// The largest difference between two pictures, or 256 if they have another size.
int Difference(const std::vector<uint8_t>& one, const std::vector<uint8_t>& other) {
  if (one.size() != other.size()) return 256;
  int most = 0;
  for (size_t i = 0; i < one.size(); ++i) most = std::max(most, std::abs(one[i] - other[i]));
  return most;
}

std::vector<uint8_t> Turned(const std::vector<uint8_t>& from, int width, int height, int turn) {
  std::vector<uint8_t> to(from.size());
  const int new_width = turn % 180 ? height : width;
  for (int y = 0; y < height; ++y) {
    for (int x = 0; x < width; ++x) {
      int to_x = x, to_y = y;
      if (turn == 90) to_x = height - 1 - y, to_y = x;
      if (turn == 180) to_x = width - 1 - x, to_y = height - 1 - y;
      if (turn == 270) to_x = y, to_y = width - 1 - x;
      std::copy_n(&from[(static_cast<size_t>(y) * width + x) * 4], 4,
                  &to[(static_cast<size_t>(to_y) * new_width + to_x) * 4]);
    }
  }
  return to;
}

void TestColors(const std::shared_ptr<hw_show::Card>& card, Viewer& viewer) {
  hw_show::Picture picture(card);
  unsigned seed = 1;
  constexpr int kSizes[][2] = {{1920, 1080}, {640, 360}, {641, 361}, {2, 2}, {1, 1}, {3840, 2160}};
  for (const auto& [width, height] : kSizes) {
    const Raw raw(width, height, seed++, 7);
    const auto shown = picture.Draw(raw.planes(), 0);
    const int difference = shown ? Difference(viewer.Read(*shown), raw.AsBefore()) : 256;
    Check(difference <= 1, std::to_string(width) + " x " + std::to_string(height) + ": at most " +
                               std::to_string(difference) + " of 255 apart");
  }
  for (const int turn : {90, 180, 270}) {
    const Raw raw(320, 181, seed++);
    const auto shown = picture.Draw(raw.planes(), turn);
    const int difference =
        shown ? Difference(viewer.Read(*shown), Turned(raw.AsBefore(), 320, 181, turn)) : 256;
    Check(difference <= 1, "turned by " + std::to_string(turn) + ": at most " +
                               std::to_string(difference) + " of 255 apart");
  }
}

void TestRefusals(const std::shared_ptr<hw_show::Card>& card) {
  hw_show::Picture picture(card);
  const Raw raw(4, 4, 1);
  auto planes = raw.planes();
  planes.width = 0;
  Check(!picture.Draw(planes, 0), "no picture without a width");
  planes.width = 16385;
  Check(!picture.Draw(planes, 0), "no picture that is too wide");
  planes.width = planes.height = 8192;
  Check(!picture.Draw(planes, 0), "no picture with too many pixels");
  planes = raw.planes();
  planes.u = nullptr;
  Check(!picture.Draw(planes, 0), "no picture without colors");
  const auto reported = hw_show::Reported();
  Check(reported.count >= 4 && reported.last.step == hw_show::Step::kSize, "the log hears of it");
  Check(picture.Draw(raw.planes(), 0).has_value(), "the next one works");

  // A card that doesn't answer can't be had here, so this only says that it didn't.
  card->tools()->is_stuck = true;
  Check(!picture.Draw(raw.planes(), 0, Thread::kFlutter), "Flutter never waits for a stuck card");
  Check(picture.Draw(raw.planes(), 0).has_value() && !card->tools()->is_stuck,
        "a picture on another thread finds out that it goes on");
  Check(picture.Draw(raw.planes(), 0, Thread::kFlutter).has_value(), "then Flutter draws again");
  hw_show::Picture on_closed(std::make_shared<hw_show::Card>(nullptr));
  Check(!on_closed.Draw(raw.planes(), 0, Thread::kFlutter), "Flutter's thread opens no card");
  Check(!hw_show::Card::Open(nullptr), "no card, no pictures");
}

// What is on the screen must stay whole while the next pictures are drawn.
void TestKept(const std::shared_ptr<hw_show::Card>& card, Viewer& viewer) {
  hw_show::Picture picture(card);
  const Raw first(64, 64, 1);
  const auto shown = picture.Draw(first.planes(), 0);
  if (!shown) return Check(false, "a picture");
  const auto second = picture.Draw(Raw(32, 32, 2).planes(), 0);
  const auto third = picture.Draw(Raw(16, 16, 3).planes(), 0);
  Check(second && third && second->handle != shown->handle && third->handle != shown->handle &&
            second->handle != third->handle,
        "three pictures in turns");
  Check(Difference(viewer.Read(*shown), first.AsBefore()) <= 1, "a picture stays for two more");
}

void TestOnlyWhenSeen(const std::shared_ptr<hw_show::Card>& card, Viewer& viewer) {
  hw_show::Newest newest(card);
  Check(!newest.Take().handle, "nothing to show at first");
  int drawn = 0;
  const auto put = [&](unsigned seed) {
    auto raw = std::make_shared<Raw>(64, 48, seed);
    newest.Put([&drawn, raw](hw_show::Picture& picture, Thread thread) {
      ++drawn;
      return picture.Draw(raw->planes(), 0, thread);
    });
  };
  const auto shows = [&](unsigned seed) {
    const auto shown = newest.Take();
    return shown.handle && Difference(viewer.Read(shown), Raw(64, 48, seed).AsBefore()) <= 1;
  };
  put(1);
  Check(drawn == 1, "the first picture is drawn right away");
  for (unsigned seed = 2; seed < 20; ++seed) put(seed);
  Check(drawn == 1, "while nobody looks, nothing is drawn");
  Check(shows(19) && drawn == 2, "a look shows the newest");
  Check(shows(19) && drawn == 2, "another look draws nothing again");
  put(20);
  Check(drawn == 3 && shows(20) && drawn == 3,
        "after a look, the next is drawn before it is asked");

  int tries = 0;
  const auto refuse = [&tries](hw_show::Picture&, Thread) {
    ++tries;
    return std::nullopt;
  };
  newest.Put(refuse);
  Check(shows(20) && tries == 1, "if the card refuses one, the one before stays");
  newest.Put(refuse);
  Check(shows(20) && tries == 2, "and Flutter's thread never tries it again");
  put(21);
  Check(shows(21), "and the next one shows");
}

void TestManyAtOnce(const std::shared_ptr<hw_show::Card>& card, IDXGIAdapter* adapter) {
  std::vector<std::future<int>> streams;
  for (unsigned i = 0; i < 15; ++i) {
    streams.push_back(std::async(std::launch::async, [&card, adapter, i] {
      Viewer viewer(adapter);
      hw_show::Newest newest(card);
      const auto raw = std::make_shared<Raw>(200 + static_cast<int>(i), 120, i);
      const auto wanted = raw->AsBefore();
      std::atomic<bool> is_over = false;
      std::thread webrtc([&] {
        while (!is_over) {
          newest.Put([raw](hw_show::Picture& picture, Thread thread) {
            return picture.Draw(raw->planes(), 0, thread);
          });
          // Without a pause, nobody else gets the lock.
          std::this_thread::sleep_for(std::chrono::milliseconds(1));
        }
      });
      const auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(20);
      int most = 0;
      int looks = 0;
      while (looks < 30) {
        if (std::chrono::steady_clock::now() > deadline) {
          most = 256;
          break;
        }
        const auto shown = newest.Take();
        std::this_thread::sleep_for(std::chrono::milliseconds(1));
        if (!shown.handle) continue;
        most = std::max(most, Difference(viewer.Read(shown), wanted));
        ++looks;
      }
      is_over = true;
      webrtc.join();
      return most;
    }));
  }
  int most = 0;
  for (auto& stream : streams) most = std::max(most, stream.get());
  Check(most <= 1, "15 streams at once: at most " + std::to_string(most) + " of 255 apart");
}

double ProcessorSeconds() {
  FILETIME unused, kernel, user;
  GetProcessTimes(GetCurrentProcess(), &unused, &unused, &kernel, &user);
  const auto seconds = [](const FILETIME& time) {
    return (static_cast<double>(time.dwHighDateTime) * 4294967296.0 + time.dwLowDateTime) / 1e7;
  };
  return seconds(kernel) + seconds(user);
}

// How flutter_webrtc and Flutter did it: RGB on the processor, and then to the card. Flutter
// copies the picture once more on the way, which is left out here.
class Before {
 public:
  explicit Before(Viewer& viewer) : viewer_(viewer) {}

  void Show(RTCVideoFrame& frame) {
    const size_t size = static_cast<size_t>(frame.width()) * frame.height() * 4;
    if (pixels_.size() != size) {
      pixels_.resize(size);
      const CD3D11_TEXTURE2D_DESC wanted(DXGI_FORMAT_R8G8B8A8_UNORM, frame.width(), frame.height(),
                                         1, 1);
      Need(viewer_.device->CreateTexture2D(&wanted, nullptr, texture_.ReleaseAndGetAddressOf()),
           "a picture");
    }
    frame.ConvertToARGB(RTCVideoFrame::Type::kABGR, pixels_.data(), 0, frame.width(),
                        frame.height());
    viewer_.context->UpdateSubresource(texture_.Get(), 0, nullptr, pixels_.data(),
                                       frame.width() * 4, 0);
    viewer_.context->Flush();
  }

 private:
  Viewer& viewer_;
  std::vector<uint8_t> pixels_;
  ComPtr<ID3D11Texture2D> texture_;
};

// How it is now. Flutter opens the picture anew each time, because there are three.
class Now {
 public:
  Now(Viewer& viewer, const std::shared_ptr<hw_show::Card>& card)
      : viewer_(viewer), picture_(card) {}

  void Show(RTCVideoFrame& frame) {
    const auto shown =
        picture_.Draw({frame.width(), frame.height(), frame.DataY(), frame.DataU(), frame.DataV(),
                       frame.StrideY(), frame.StrideU(), frame.StrideV()},
                      0);
    if (!shown) return Check(false, "a picture while measuring");
    const auto texture = viewer_.Open(*shown);
    ComPtr<ID3D11ShaderResourceView> view;
    Need(viewer_.device->CreateShaderResourceView(texture.Get(), nullptr, &view), "a view");
  }

 private:
  Viewer& viewer_;
  hw_show::Picture picture_;
};

template <typename Way>
void Measure(const char* name, int width, int height, int rate,
             std::vector<std::unique_ptr<Way>> ways) {
  // Two different pictures, so that nothing can leave out work.
  const auto one = Raw(width, height, 1).frame();
  const auto other = Raw(width, height, 2).frame();
  for (auto& way : ways) way->Show(*one);

  using Clock = std::chrono::steady_clock;
  const int pictures = rate * 4;
  const auto pause = std::chrono::nanoseconds(1000000000 / rate);
  std::vector<double> times;
  const double before = ProcessorSeconds();
  const auto start = Clock::now();
  for (int i = 0; i < pictures; ++i) {
    std::this_thread::sleep_until(start + i * pause);
    for (auto& way : ways) {
      const auto begin = Clock::now();
      way->Show(i % 2 ? *one : *other);
      times.push_back(std::chrono::duration<double, std::milli>(Clock::now() - begin).count());
    }
  }
  const double load =
      (ProcessorSeconds() - before) / std::chrono::duration<double>(Clock::now() - start).count();
  std::sort(times.begin(), times.end());
  std::printf(
      "       %2zu x %4d x %4d at %d, %-6s: %5.1f%% of a core, %5.2f ms a picture, "
      "slowest of 100 %5.2f ms\n",
      ways.size(), width, height, rate, name, load * 100, times[times.size() / 2],
      times[times.size() * 99 / 100]);
  std::fflush(stdout);
}

void MeasureAll(const std::shared_ptr<hw_show::Card>& card, Viewer& viewer) {
  constexpr struct {
    size_t streams;
    int width, height, rate;
  } kCases[] = {{1, 1920, 1080, 60}, {1, 3440, 1440, 60}, {1, 3840, 2160, 60}, {15, 640, 360, 30}};
  timeBeginPeriod(1);
  for (const auto& wanted : kCases) {
    std::vector<std::unique_ptr<Before>> before;
    std::vector<std::unique_ptr<Now>> now;
    for (size_t i = 0; i < wanted.streams; ++i) {
      before.push_back(std::make_unique<Before>(viewer));
      now.push_back(std::make_unique<Now>(viewer, card));
    }
    Measure("before", wanted.width, wanted.height, wanted.rate, std::move(before));
    Measure("now", wanted.width, wanted.height, wanted.rate, std::move(now));
  }
  timeEndPeriod(1);
}

}  // namespace

int main() {
  ComPtr<IDXGIFactory1> factory;
  Need(CreateDXGIFactory1(IID_PPV_ARGS(&factory)), "looking for cards");
  ComPtr<IDXGIAdapter1> adapter;
  int cards = 0;
  for (UINT i = 0; factory->EnumAdapters1(i, adapter.ReleaseAndGetAddressOf()) == S_OK; ++i) {
    DXGI_ADAPTER_DESC1 about = {};
    Need(adapter->GetDesc1(&about), "what card it is");
    const bool is_processor = hw_show::Card::IsProcessor(about);
    // Only where there is nothing better.
    if (is_processor && cards > 0) continue;
    ++cards;
    std::printf("\n%ls%s\n", about.Description, is_processor ? " (the processor)" : "");
    if (is_processor) Check(!hw_show::Card::Open(adapter.Get()), "the processor is no card");
    const auto start = std::chrono::steady_clock::now();
    const auto card = hw_show::Card::Open(adapter.Get(), true);
    const std::chrono::duration<double, std::milli> took = std::chrono::steady_clock::now() - start;
    Check(card != nullptr, "opening it, in " + std::to_string(took.count()) + " ms");
    if (!card) continue;
    Viewer viewer(adapter.Get());
    TestColors(card, viewer);
    TestRefusals(card);
    TestKept(card, viewer);
    TestOnlyWhenSeen(card, viewer);
    TestManyAtOnce(card, adapter.Get());
    MeasureAll(card, viewer);
  }
  Check(cards > 0, "a card");
  std::printf("\n%s\n", failures ? "Something is wrong" : "All is right");
  return failures ? 1 : 0;
}
