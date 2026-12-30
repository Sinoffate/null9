// Tries the buffer with random sizes, numbers and times of pictures and sound. README.md says
// how to run it.
#include <algorithm>
#include <cstdlib>

#include "stream_buffer.h"

using namespace stream_buffer;

namespace {

void Check(bool is_right) {
  if (!is_right) std::abort();
}

// Reads the random input as numbers.
class Choices {
 public:
  Choices(const uint8_t* data, size_t size) : data_(data), size_(size) {}

  bool IsOver() const { return size_ == 0; }

  uint32_t Below(uint32_t limit) {
    uint32_t value = 0;
    for (int i = 0; i < 4 && size_ > 0; ++i, ++data_, --size_) value = value << 8 | *data_;
    return value % limit;
  }

 private:
  const uint8_t* data_;
  size_t size_;
};

// Whether all of it can be decoded, and is no older than promised.
void CheckKept(const Kept& kept, Duration length, Time now) {
  for (size_t i = 0; i < kept.pictures.size(); ++i) {
    const Picture& one = kept.pictures[i];
    Check(one.data != nullptr && !one.data->empty() && one.data->size() <= kLargestPicture);
    Check(one.came_at >= now - length - kLongestExtra);
    if (one.is_key) continue;
    Check(i > 0 && one.format == kept.pictures[i - 1].format);
    Check(one.shown_at >= kept.pictures[i - 1].shown_at);
    // It names the picture that it follows, see below.
    Check(one.width == kept.pictures[i - 1].height);
  }
  for (const auto& sound : kept.sound) Check(!sound->samples.empty());
}

}  // namespace

extern "C" int LLVMFuzzerTestOneInput(const uint8_t* data, size_t size) {
  static const std::vector<uint8_t> bytes(kLargestPicture + 1, 1);
  static const std::vector<int16_t> samples(20000, 1);
  Choices choices(data, size);
  const Limits limits{std::chrono::seconds(choices.Below(choices.Below(4) == 0 ? 200 : 20)),
                      choices.Below(64 << 20)};
  const Duration length = std::min<Duration>(limits.length, kLongest);
  StreamBuffer buffer(limits);
  Time now{std::chrono::hours(1)};
  bool is_stopped = false;
  // Every picture that is sent gets a number, and says which one it follows.
  int number = 0;
  while (!choices.IsOver()) {
    switch (choices.Below(8)) {
      case 0:
      case 1:
      case 2: {
        // Mostly small, and now and then as large as they get, or one byte too large.
        const uint32_t kind = choices.Below(16);
        const size_t length_of_one = kind == 0   ? kLargestPicture + choices.Below(2)
                                     : kind == 1 ? choices.Below(kLargestPicture)
                                                 : choices.Below(20000);
        const auto format = static_cast<Format>(choices.Below(16) == 0 ? 1 : 0);
        const auto until = std::chrono::milliseconds(static_cast<int>(choices.Below(60000)) - 30000);
        buffer.AddPicture(format, choices.Below(8) == 0, number, number + 1, 0, until,
                          bytes.data(), length_of_one, now);
        ++number;
        break;
      }
      case 3: {
        // A flood.
        const uint32_t count = choices.Below(2000);
        const uint32_t each = choices.Below(300);
        for (uint32_t i = 0; i < count; ++i, ++number) {
          buffer.AddPicture(Format::kVp8, i == 0, number, number + 1, 0, {}, bytes.data(), each,
                            now);
        }
        break;
      }
      case 4:
        buffer.AddSound(samples.data(), static_cast<int>(choices.Below(60000)) - 1000,
                        static_cast<int>(choices.Below(4)), choices.Below(5000), now);
        break;
      case 5:
        now += std::chrono::milliseconds(choices.Below(choices.Below(4) == 0 ? 200000 : 100));
        CheckKept(buffer.Copy(now), length, now);
        break;
      case 6:
        buffer.WantsKeyFrame(now);
        break;
      default:
        if (choices.Below(16) == 0) {
          buffer.Stop();
          is_stopped = true;
        } else if (choices.Below(8) == 0) {
          buffer.Clear();
          Check(buffer.bytes() == 0);
        }
    }
    Check(buffer.bytes() <= limits.bytes);
    if (is_stopped) Check(buffer.bytes() == 0 && !buffer.WantsKeyFrame(now));
  }
  CheckKept(buffer.Copy(now), length, now);
  return 0;
}
