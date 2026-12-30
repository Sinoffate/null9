// Checks the encoders on this computer's graphics cards under Linux, and measures them.
//
// With `made-up`, it uses the driver of made_up_driver.cc instead, which needs no card. It opens
// the frames again with ffmpeg.
#include <sys/prctl.h>
#include <sys/resource.h>
#include <unistd.h>

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <functional>
#include <map>
#include <string>
#include <thread>
#include <vector>

#include "../parts.h"
#include "encoder.h"
#include "h264_headers.h"

namespace {

using hw_share::Encoder;
using hw_share::Failure;
using hw_share::Format;
using hw_share::Frame;
using hw_share::Planes;
using hw_share::Wanted;
using Clock = std::chrono::steady_clock;
using Open = std::function<std::unique_ptr<Encoder>(const Wanted&, Failure*)>;

int problems = 0;

void Expect(bool is_right, const char* what) {
  if (is_right) return;
  ++problems;
  std::printf("  WRONG: %s\n", what);
}

// Something like a desktop: text that scrolls on the left, and on the right soft colors that
// move, with detail in them. If it `is_busy`, a part of the right is noise that is new in every
// picture, so that the encoder needs all the bits that it may use.
class Scene {
 public:
  Scene(int width, int height, bool is_busy)
      : width_(width), height_(height), is_busy_(is_busy) {
    uint32_t random = 1;
    // The same twice, one below the other. The picture moves over it, and never jumps.
    y_.resize(static_cast<size_t>(width) * height * 2);
    uv_.resize(y_.size() / 2);
    for (int y = 0; y < height; ++y) {
      for (int x = 0; x < width; ++x) {
        random = random * 1664525 + 1013904223;
        const auto spot = static_cast<int>(random >> 24);
        int light;
        if (x < width / 2) {
          // The letters are two wide and three high.
          const uint32_t letter = static_cast<uint32_t>(y / 3 * 7919 + x / 2) * 2654435761U;
          light = y / 21 % 2 == 0 && letter >> 30 ? 40 : 230;
        } else {
          light = 126 + static_cast<int>(60 * std::sin(x * 0.011 + y * 0.017)) + spot / 16;
        }
        y_[static_cast<size_t>(y) * width + x] = static_cast<uint8_t>(light);
      }
    }
    for (int y = 0; y < height / 2; ++y) {
      for (int x = 0; x < width; ++x) {
        const bool is_text = x < width / 2;
        const double turn = x / 2 * 0.013 + y * 0.021 + (x % 2 ? 2 : 0);
        uv_[static_cast<size_t>(y) * width + x] =
            static_cast<uint8_t>(is_text ? 128 : 128 + 50 * std::sin(turn));
      }
    }
    std::copy_n(y_.begin(), y_.size() / 2, y_.begin() + static_cast<ptrdiff_t>(y_.size() / 2));
    std::copy_n(uv_.begin(), uv_.size() / 2, uv_.begin() + static_cast<ptrdiff_t>(uv_.size() / 2));
  }

  void Draw(int frame, const Planes& to) const {
    const int down = frame * 4 % height_ / 2 * 2;
    Copy(y_, down, height_, to.y, to.y_stride);
    Copy(uv_, down / 2, height_ / 2, to.uv, to.uv_stride);
    if (!is_busy_) return;
    uint32_t random = static_cast<uint32_t>(frame) * 2654435761U + 1;
    for (int y = height_ / 4 * 3; y < height_; ++y) {
      const uint8_t* const from = &y_[static_cast<size_t>(down + y) * width_];
      uint8_t* const row = to.y + static_cast<ptrdiff_t>(y) * to.y_stride;
      for (int x = width_ / 4 * 3; x < width_; ++x) {
        random = random * 1664525 + 1013904223;
        row[x] = static_cast<uint8_t>(from[x] ^ random >> 27);
      }
    }
  }

  // As a decoder gives it back.
  std::vector<uint8_t> Whole(int frame) const {
    std::vector<uint8_t> result(static_cast<size_t>(width_) * height_ * 3 / 2);
    Draw(frame, {result.data(), width_, &result[static_cast<size_t>(width_) * height_], width_});
    return result;
  }

 private:
  void Copy(const std::vector<uint8_t>& from, int first, int rows, uint8_t* to, int stride) const {
    for (int y = 0; y < rows; ++y) {
      std::memcpy(to + static_cast<ptrdiff_t>(y) * stride,
                  &from[static_cast<size_t>(first + y) * width_], width_);
    }
  }

  const int width_;
  const int height_;
  const bool is_busy_;
  std::vector<uint8_t> y_;
  std::vector<uint8_t> uv_;
};

// How alike two pictures are, in decibels. Above 30 looks right, and 1 more is a difference
// that can just be seen.
double Likeness(const uint8_t* a, const uint8_t* b, size_t size) {
  int64_t sum = 0;
  for (size_t i = 0; i < size; ++i) {
    const int difference = a[i] - b[i];
    sum += difference * difference;
  }
  if (!sum) return 99;
  return 10 * std::log10(255.0 * 255.0 * static_cast<double>(size) / static_cast<double>(sum));
}

std::unique_ptr<Encoder> MustOpen(const Open& open, const Wanted& wanted) {
  Failure failure = {};
  auto encoder = open(wanted, &failure);
  if (!encoder) throw failure;
  return encoder;
}

// Waits for the frames that are still being encoded.
void TakeRest(Encoder* encoder, size_t sent, std::vector<Frame>* frames) {
  const auto until = Clock::now() + std::chrono::seconds(1);
  while (frames->size() < sent && Clock::now() < until) {
    Frame frame;
    if (encoder->Take(&frame, std::chrono::milliseconds(1))) frames->push_back(std::move(frame));
  }
}

// Gives every picture to `look`. Returns how many there were, or below 0 without ffmpeg.
int Decode(const std::vector<Frame>& frames, Format format, size_t size,
           const std::function<void(int, const uint8_t*)>& look) {
  if (std::system("ffmpeg -version > /dev/null 2>&1") != 0) return -1;
  char path[] = "/tmp/hw-share-test-XXXXXX";
  const int made = mkstemp(path);
  if (made < 0) return -1;
  close(made);
  {
    std::ofstream file(path, std::ios::binary);
    for (const Frame& frame : frames) {
      file.write(reinterpret_cast<const char*>(frame.data.data()),
                 static_cast<std::streamsize>(frame.data.size()));
    }
  }
  // The rate itself doesn't matter. Without one, older versions of ffmpeg work it out wrongly, and
  // leave out or repeat pictures.
  const std::string command = std::string("ffmpeg -v error -xerror -r 30 -f ") +
                              (format == Format::kAv1    ? "obu"
                               : format == Format::kH265 ? "hevc"
                                                         : "h264") + " -i " + path +
                              " -f rawvideo -pix_fmt nv12 -";
  FILE* const pipe = popen(command.c_str(), "r");
  int count = 0;
  std::vector<uint8_t> picture(size);
  while (pipe && std::fread(picture.data(), 1, size, pipe) == size) look(count++, picture.data());
  const bool is_fine = pipe && pclose(pipe) == 0;
  unlink(path);
  Expect(is_fine, "ffmpeg has to find nothing wrong");
  return count;
}

// Whether the pictures arrive, whole and in order, with key frames only when asked for. After a
// key frame the bitrate leaves a picture blurred at first, whatever encodes it, so it only has to
// be more like its own drawing than like the next one, which is 10 dB. After half a second at 60
// it has to look right.
void CheckPictures(const Open& open, const Wanted& wanted, double least_at_first, double least) {
  constexpr int kSettles = 30;
  // More than the frame numbers go up to, which then begin again.
  constexpr int kCount = 330;
  constexpr int kAskAt[] = {45, 46};
  const Scene scene(wanted.width, wanted.height, false);
  const auto encoder = MustOpen(open, wanted);
  std::printf("  %s, %dx%d\n", encoder->name().c_str(), wanted.width, wanted.height);

  // It stands still for a while in the middle.
  const auto drawn = [](int i) { return i < 100 ? i : std::max(100, i - 50); };
  std::vector<Frame> frames;
  for (int i = 0; i < kCount; ++i) {
    Planes target;
    bool is_free = false;
    for (int attempt = 0; attempt < 200 && !is_free; ++attempt) {
      Frame frame;
      while (encoder->Take(&frame, {})) frames.push_back(std::move(frame));
      is_free = encoder->Target(&target);
      if (!is_free) std::this_thread::sleep_for(std::chrono::milliseconds(2));
    }
    if (!is_free) throw Failure{0, "the encoder stopped taking pictures"};
    scene.Draw(drawn(i), target);
    encoder->Send(1'000'000LL * i / wanted.frame_rate, i == kAskAt[0] || i == kAskAt[1]);
  }
  TakeRest(encoder.get(), kCount, &frames);

  Expect(frames.size() == kCount, "one frame has to come out for each picture");
  std::string keys;
  int64_t last = -1;
  bool is_in_order = true;
  for (size_t i = 0; i < frames.size(); ++i) {
    is_in_order &= frames[i].time_us > last;
    last = frames[i].time_us;
    if (frames[i].is_key) keys += " " + std::to_string(i);
  }
  Expect(is_in_order, "frames have to come out in order");
  Expect(keys == " 0 45 46", "key frames have to come when asked for only");
  if (wanted.format != Format::kH264) hw_share::PrintParts(frames, wanted.format);
  if (wanted.format == Format::kAv1) {
    Expect(hw_share::HaveAv1Headers(frames), "each key frame has to have the sequence header");
  }

  const size_t light = static_cast<size_t>(wanted.width) * wanted.height;
  double worst_at_first = 99;
  double worst = 99;
  double sum = 0;
  const int decoded = Decode(frames, wanted.format, light * 3 / 2, [&](int i, const uint8_t* picture) {
    const std::vector<uint8_t> original = scene.Whole(drawn(i));
    const double likeness = std::min(Likeness(original.data(), picture, light),
                                     Likeness(&original[light], picture + light, light / 2));
    const bool is_settled = i >= kSettles && (i < kAskAt[0] || i >= kAskAt[1] + kSettles);
    double& so_far = is_settled ? worst : worst_at_first;
    so_far = std::min(so_far, likeness);
    sum += likeness;
  });
  if (decoded < 0) {
    std::printf("  ffmpeg is not installed, so nobody looked at the pictures.\n");
    Expect(false, "install ffmpeg and try again");
    return;
  }
  Expect(decoded == kCount, "every frame has to give a picture");
  size_t bytes = 0;
  for (const Frame& frame : frames) bytes += frame.data.size();
  std::printf("  %.1f dB, at least %.1f (%.1f after a key frame), %.0f kbps of %d\n",
              sum / std::max(1, decoded), worst, worst_at_first,
              static_cast<double>(bytes) * 8 * wanted.frame_rate / kCount / 1000, wanted.kbps);
  Expect(worst_at_first >= least_at_first && worst >= least,
         "the decoded pictures have to look like the drawn ones");
}

double ProcessorSeconds() {
  rusage used = {};
  getrusage(RUSAGE_SELF, &used);
  const auto seconds = [](const timeval& time) {
    return static_cast<double>(time.tv_sec) + static_cast<double>(time.tv_usec) / 1e6;
  };
  return seconds(used.ru_utime) + seconds(used.ru_stime);
}

// Encodes at full speed for a while, as a share would.
void Measure(const Open& open, const Wanted& wanted) {
  constexpr int kSeconds = 6;
  const Scene scene(wanted.width, wanted.height, true);
  const auto encoder = MustOpen(open, wanted);
  const int count = wanted.frame_rate * kSeconds;
  std::vector<Frame> frames;
  size_t sent = 0;
  const auto start = Clock::now();
  const double processor = ProcessorSeconds();
  for (int i = 0; i < count; ++i) {
    std::this_thread::sleep_until(start +
                                  std::chrono::microseconds(1'000'000LL * i / wanted.frame_rate));
    Frame frame;
    while (encoder->Take(&frame, {})) frames.push_back(std::move(frame));
    // Halfway, as when the connection gets worse.
    if (i == count / 2) {
      Expect(encoder->SetBitrate(wanted.kbps / 2), "the encoder has to accept another bitrate");
    }
    Planes target;
    if (!encoder->Target(&target)) continue;
    scene.Draw(i, target);
    encoder->Send(1'000'000LL * i / wanted.frame_rate, i == 0);
    ++sent;
  }
  TakeRest(encoder.get(), sent, &frames);
  const double seconds = std::chrono::duration<double>(Clock::now() - start).count();
  const double used = ProcessorSeconds() - processor;

  std::vector<int64_t> took;
  // The first second of each half is left out, while the encoder settles.
  double bits[2] = {};
  for (const Frame& frame : frames) {
    took.push_back(frame.took_us);
    const double at = static_cast<double>(frame.time_us) / 1e6;
    const int half = at < kSeconds / 2.0 ? 0 : 1;
    if (at - half * kSeconds / 2.0 >= 1) bits[half] += static_cast<double>(frame.data.size()) * 8;
  }
  std::sort(took.begin(), took.end());
  const auto at = [&](double part) {
    if (took.empty()) return 0.0;
    const auto place = static_cast<size_t>(part * static_cast<double>(took.size() - 1));
    return static_cast<double>(took[place]) / 1000;
  };
  const double full = bits[0] / (kSeconds / 2.0 - 1) / 1000;
  const double half = bits[1] / (kSeconds / 2.0 - 1) / 1000;
  std::printf("  %dx%d at %d: %.1f frames a second, processor %.0f%% of one core, "
              "%.1f ms a frame (slowest 1%%: %.1f), %.0f then %.0f kbps of %d then %d\n",
              wanted.width, wanted.height, wanted.frame_rate,
              static_cast<double>(frames.size()) / seconds, used / seconds * 100, at(0.5),
              at(0.99), full, half, wanted.kbps, wanted.kbps / 2);
  if (frames.size() < static_cast<size_t>(count) * 95 / 100) {
    // Small cards are not fast enough for 4K. A share then has to use fewer frames.
    std::printf("  This card can't keep up with that.\n");
    Expect(wanted.height > 1080, "too many frames were left out");
  }
  Expect(half < full * 0.75, "the bitrate has to follow a change");
}

// Runs one part of the test, and goes on with the next if it fails.
template <typename Part>
void Try(const char* what, Part part) {
  try {
    part();
  } catch (const Failure& failure) {
    ++problems;
    std::printf("  WRONG: %s failed at \"%s\" with %d\n", what, failure.where, failure.code);
  }
  std::fflush(stdout);
}

// Whether this encoder works at all.
bool IsThere(const char* what, const Open& open, Format format = Format::kH264) {
  Failure failure = {};
  if (open({1920, 1080, 60, 12000, format}, &failure)) return true;
  std::printf("%s: not here (\"%s\", %d)\n", what, failure.where ? failure.where : "none found",
              failure.code);
  return false;
}

void TestCard(const Open& open, bool is_measured, Format format = Format::kH264) {
  Try("the check of the pictures",
      [&] { CheckPictures(open, {1920, 1080, 60, 8000, format}, 13, 30); });
  if (!is_measured) return;
  // Neither a multiple of 16.
  Try("the check of a small picture",
      [&] { CheckPictures(open, {854, 482, 30, 4000, format}, 13, 30); });
  for (const Wanted& wanted : {Wanted{1920, 1080, 60, 12000, format},
                               Wanted{3840, 2160, 60, 40000, format}}) {
    Try("the measurement", [&] { Measure(open, wanted); });
  }
}

void TestLevels() {
  const auto level = [](int width, int height, int frame_rate, int kbps) {
    return hw_share::LevelOf({width, height, frame_rate, kbps, true});
  };
  Expect(level(1280, 720, 30, 4000) == 31, "720p at 30 needs level 3.1");
  Expect(level(1920, 1080, 30, 8000) == 40, "1080p at 30 needs level 4");
  Expect(level(1920, 1080, 60, 12000) == 42, "1080p at 60 needs level 4.2");
  Expect(level(1920, 1080, 30, 60000) == 50, "a high bitrate needs a high level");
  Expect(level(3840, 2160, 60, 40000) == 52, "4K at 60 needs level 5.2");
}

int TestMadeUp() {
  TestLevels();
  const Open open = [](const Wanted& wanted, Failure* failure) {
    // Any device will do, because the variables of libva name the driver.
    return hw_share::OpenVaapiOn("/dev/null", wanted, failure);
  };
  // It loses nothing, so the pictures have to be the same.
  Try("a whole number of blocks", [&] { CheckPictures(open, {320, 192, 60, 8000}, 99, 99); });
  Try("other sizes", [&] { CheckPictures(open, {322, 182, 30, 8000}, 99, 99); });
  Failure failure = {};
  Expect(!open({8192, 4320, 60, 8000}, &failure), "a picture can be too large");
  for (const Format format : {Format::kH265, Format::kAv1}) {
    Expect(!open({320, 192, 60, 8000, format}, &failure) && failure.where,
           "VA-API only makes H.264 so far");
  }
  // A key frame of AV1: a delimiter, the header of the video and a picture of 200 bytes.
  std::vector<uint8_t> av1 = {0x12, 0, 0x0a, 1, 0, 0x32, 0xc8, 1};
  av1.resize(av1.size() + 200);
  const auto parts = hw_share::Av1Parts(av1);
  Expect(parts.size() == 3 && parts[1].kind == hw_share::kAv1SequenceHeader &&
             parts[1].start == 2 && parts[1].end == 5 && parts[2].end == av1.size(),
         "the parts of AV1 have to be found");
  av1.pop_back();
  Expect(hw_share::Av1Parts(av1).size() == 2, "a part that is cut off is none");
  Expect(!hw_share::OpenVaapiOn("/dev/none", {320, 192, 60, 8000}, &failure) && failure.where,
         "a card can be missing");
  std::printf(problems ? "%d things are wrong.\n" : "Everything is right.\n", problems);
  return problems ? 1 : 0;
}

int TestCards() {
  int working = 0;
  const auto nvenc = [](int preset) -> Open {
    return [preset](const Wanted& wanted, Failure* failure) {
      return hw_share::OpenNvenc(wanted, preset, failure);
    };
  };
  if (IsThere("NVENC", nvenc(hw_share::kBestPreset))) {
    ++working;
    for (int preset = hw_share::kFastestPreset; preset <= hw_share::kBestPreset; ++preset) {
      TestCard(nvenc(preset), preset == hw_share::kBestPreset);
    }
    for (const Format format : {Format::kH265, Format::kAv1}) {
      const std::string name = hw_share::NameOf(format);
      if (!IsThere(("NVENC with " + name).c_str(), nvenc(hw_share::kBestPreset), format)) continue;
      std::printf("%s\n", name.c_str());
      for (const int preset : {hw_share::kFastestPreset, hw_share::kBestPreset}) {
        TestCard(nvenc(preset), preset == hw_share::kBestPreset, format);
      }
    }
  }
  for (int number = 128; number < 136; ++number) {
    const std::string device = "/dev/dri/renderD" + std::to_string(number);
    if (access(device.c_str(), F_OK) != 0) continue;
    const Open open = [device](const Wanted& wanted, Failure* failure) {
      return hw_share::OpenVaapiOn(device, wanted, failure);
    };
    if (!IsThere(("VA-API on " + device).c_str(), open)) continue;
    ++working;
    std::printf("%s\n", device.c_str());
    TestCard(open, true);
  }
  if (problems) {
    std::printf("%d things are wrong.\n", problems);
  } else if (!working) {
    std::printf("No graphics card here can encode, so shares would use the processor.\n");
  } else {
    std::printf("Everything is right. The graphics card encodes.\n");
  }
  return problems ? 1 : 0;
}

}  // namespace

int main(int count, char** arguments) {
  // The share part does this too, so that no other program can read the keys. A driver must not
  // mind.
  prctl(PR_SET_DUMPABLE, 0);
  return count > 1 && std::strcmp(arguments[1], "made-up") == 0 ? TestMadeUp() : TestCards();
}
