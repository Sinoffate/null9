#include <pulse/error.h>
#include <pulse/simple.h>

#include <chrono>
#include <cstdio>

#include "device.h"

namespace second_device {

bool PlayOn(const std::string& name, SecondPlayer& player, std::atomic<bool>& stop) {
  constexpr size_t kFrames = 240;
  const pa_sample_spec spec{PA_SAMPLE_S16LE, 48000, 2};
  // Asks for 20 ms on the device's side.
  pa_buffer_attr buffer{};
  buffer.maxlength = static_cast<uint32_t>(-1);
  buffer.tlength = 960 * 4;
  buffer.prebuf = static_cast<uint32_t>(-1);
  buffer.minreq = kFrames * 4;
  buffer.fragsize = static_cast<uint32_t>(-1);
  int error = 0;
  pa_simple* out =
      pa_simple_new(nullptr, "null9-trial", PA_STREAM_PLAYBACK,
                    name.empty() ? nullptr : name.c_str(), "second device", &spec,
                    nullptr, &buffer, &error);
  if (out == nullptr) {
    printf("second device: %s\n", pa_strerror(error));
    return false;
  }
  int16_t samples[kFrames * 2];
  while (!stop) {
    player.Pull(samples, kFrames,
                std::chrono::duration<double>(std::chrono::steady_clock::now().time_since_epoch()).count());
    if (pa_simple_write(out, samples, sizeof samples, &error) < 0) {
      printf("second device: %s\n", pa_strerror(error));
      break;
    }
  }
  pa_simple_free(out);
  return true;
}

}  // namespace second_device
