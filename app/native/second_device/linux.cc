// Plays through PulseAudio, or through PipeWire, which takes the same calls.
#include <pthread.h>
#include <pulse/pulseaudio.h>
#include <pulse/simple.h>

#include <memory>

#include "output.h"

namespace second_device {

namespace {

constexpr size_t kFrames = 240;

// WebRTC knows a speaker by its description, and PulseAudio opens it by its name.
struct Search {
  const std::string& description;
  std::string name;
};

std::string NameOf(const std::string& description) {
  const std::unique_ptr<pa_mainloop, decltype(&pa_mainloop_free)> loop(
      pa_mainloop_new(), &pa_mainloop_free);
  if (!loop)
    return "";
  const std::unique_ptr<pa_context, decltype(&pa_context_unref)> context(
      pa_context_new(pa_mainloop_get_api(loop.get()), "Null9"), &pa_context_unref);
  if (!context ||
      pa_context_connect(context.get(), nullptr, PA_CONTEXT_NOFLAGS, nullptr) < 0)
    return "";
  Search search{description, ""};
  const auto turn = [&loop] {
    return pa_mainloop_iterate(loop.get(), 1, nullptr) >= 0;
  };
  while (PA_CONTEXT_IS_GOOD(pa_context_get_state(context.get())) &&
         pa_context_get_state(context.get()) != PA_CONTEXT_READY && turn()) {
  }
  if (pa_context_get_state(context.get()) == PA_CONTEXT_READY) {
    pa_operation* list = pa_context_get_sink_info_list(
        context.get(),
        [](pa_context*, const pa_sink_info* sink, int end, void* data) {
          auto* wanted = static_cast<Search*>(data);
          if (end == 0 && wanted->name.empty() &&
              wanted->description == sink->description)
            wanted->name = sink->name;
        },
        &search);
    while (list != nullptr && pa_operation_get_state(list) == PA_OPERATION_RUNNING &&
           turn()) {
    }
    if (list != nullptr)
      pa_operation_unref(list);
  }
  pa_context_disconnect(context.get());
  return search.name;
}

class PulseOutput : public Output {
 public:
  explicit PulseOutput(pa_simple* out) : out_(out) {}
  ~PulseOutput() override { pa_simple_free(out_); }

  // If the speaker is unplugged, PulseAudio goes on with another one by itself. The app
  // sees that it is gone from the list.
  bool Play(const std::function<void(int16_t*, size_t)>& fill) override {
    int16_t samples[kFrames * 2];
    fill(samples, kFrames);
    return pa_simple_write(out_, samples, sizeof(samples), nullptr) >= 0;
  }

  double LateMs() override {
    int error = 0;
    const pa_usec_t late = pa_simple_get_latency(out_, &error);
    return error != 0 ? 0 : static_cast<double>(late) / 1000;
  }

 private:
  pa_simple* const out_;
};

}  // namespace

Output* Open(const std::string& id) {
  // Before other work, as WebRTC does for its own speaker. Many systems don't allow it, and
  // then it plays as it is.
  const sched_param priority{sched_get_priority_min(SCHED_FIFO) + 1};
  pthread_setschedparam(pthread_self(), SCHED_FIFO, &priority);
  const std::string name = NameOf(id);
  if (name.empty())
    return nullptr;
  const pa_sample_spec spec{PA_SAMPLE_S16LE, 48000, 2};
  // Asks for 20 ms on the speaker's side. The largest number leaves it to the system.
  constexpr auto kAnything = static_cast<uint32_t>(-1);
  const pa_buffer_attr buffer{kAnything, 960 * 4, kAnything, kFrames * 4, kAnything};
  pa_simple* out =
      pa_simple_new(nullptr, "Null9", PA_STREAM_PLAYBACK, name.c_str(), "Streams", &spec,
                    nullptr, &buffer, nullptr);
  return out == nullptr ? nullptr : new PulseOutput(out);
}

}  // namespace second_device
