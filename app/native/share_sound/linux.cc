// Records each program that plays sound by itself, through PulseAudio. PipeWire takes the
// same calls. Recording the speaker instead would be simpler, but has the call in it.
#include <pulse/pulseaudio.h>
#include <unistd.h>
#include <xcb/xcb.h>

#include <cstdlib>
#include <fstream>
#include <map>
#include <set>
#include <string>

#include "mixer.h"

namespace share_sound {

namespace {

// 0 if there is no such process.
uint32_t ParentOf(uint32_t process) {
  std::ifstream file("/proc/" + std::to_string(process) + "/stat");
  std::string line;
  std::getline(file, line);
  // The name comes first, and can contain anything.
  const size_t end = line.rfind(')');
  if (end == std::string::npos || end + 4 > line.size())
    return 0;
  return static_cast<uint32_t>(std::strtoul(line.c_str() + end + 4, nullptr, 10));
}

bool IsPartOf(uint32_t process, uint32_t program) {
  for (int i = 0; i < 100 && process != 0; i++) {
    if (process == program)
      return true;
    process = ParentOf(process);
  }
  return false;
}

uint32_t ProcessIn(const pa_proplist* properties) {
  const char* text =
      pa_proplist_gets(properties, PA_PROP_APPLICATION_PROCESS_ID);
  return text == nullptr
             ? 0
             : static_cast<uint32_t>(std::strtoul(text, nullptr, 10));
}

class PulseSound : public ShareSound {
 public:
  // Takes only `program`, or everything but that.
  PulseSound(Take take, uint32_t program, bool is_only)
      : program_(program), is_only_(is_only), mixer_(std::move(take)) {}

  ~PulseSound() override {
    if (loop_ == nullptr)
      return;
    // Nothing below runs any more after this.
    pa_threaded_mainloop_stop(loop_);
    Disconnect();
    pa_threaded_mainloop_free(loop_);
  }

  bool Start() {
    loop_ = pa_threaded_mainloop_new();
    if (loop_ == nullptr)
      return false;
    if (!Connect() || pa_threaded_mainloop_start(loop_) < 0)
      return false;
    pa_threaded_mainloop_lock(loop_);
    pa_context_state_t state;
    while (PA_CONTEXT_IS_GOOD(state = pa_context_get_state(context_)) &&
           state != PA_CONTEXT_READY) {
      pa_threaded_mainloop_wait(loop_);
    }
    pa_threaded_mainloop_unlock(loop_);
    return state == PA_CONTEXT_READY;
  }

 private:
  static void Done(pa_operation* operation) {
    if (operation != nullptr)
      pa_operation_unref(operation);
  }

  bool Connect() {
    context_ = pa_context_new(pa_threaded_mainloop_get_api(loop_), "Null9");
    if (context_ == nullptr)
      return false;
    pa_context_set_state_callback(context_, OnState, this);
    return pa_context_connect(context_, nullptr, PA_CONTEXT_NOAUTOSPAWN,
                              nullptr) >= 0;
  }

  void Disconnect() {
    while (!recordings_.empty())
      End(recordings_.begin()->first);
    seen_.clear();
    unknown_.clear();
    if (context_ == nullptr)
      return;
    pa_context_set_state_callback(context_, nullptr, nullptr);
    pa_context_set_subscribe_callback(context_, nullptr, nullptr);
    pa_context_disconnect(context_);
    pa_context_unref(context_);
    context_ = nullptr;
  }

  static void OnState(pa_context* context, void* data) {
    auto* self = static_cast<PulseSound*>(data);
    const pa_context_state_t state = pa_context_get_state(context);
    if (state == PA_CONTEXT_READY) {
      pa_context_set_subscribe_callback(context, OnEvent, self);
      Done(pa_context_subscribe(context, PA_SUBSCRIPTION_MASK_SINK_INPUT,
                                nullptr, nullptr));
      self->Look();
    } else if (!PA_CONTEXT_IS_GOOD(state)) {
      self->TryLater();
    }
    pa_threaded_mainloop_signal(self->loop_, 0);
  }

  // Not at once, because what failed can go on failing.
  void TryLater() {
    if (later_ != nullptr)
      return;
    timeval time;
    pa_timeval_add(pa_gettimeofday(&time), PA_USEC_PER_SEC);
    pa_mainloop_api* api = pa_threaded_mainloop_get_api(loop_);
    later_ = api->time_new(api, &time, OnLater, this);
  }

  static void OnLater(pa_mainloop_api* api, pa_time_event* event,
                      const timeval*, void* data) {
    auto* self = static_cast<PulseSound*>(data);
    api->time_free(event);
    self->later_ = nullptr;
    if (self->context_ != nullptr &&
        PA_CONTEXT_IS_GOOD(pa_context_get_state(self->context_))) {
      self->Look();
      return;
    }
    // The sound server has stopped. It usually starts again.
    self->Disconnect();
    if (!self->Connect())
      self->TryLater();
  }

  static void OnEvent(pa_context*, pa_subscription_event_type_t, uint32_t,
                      void* self) {
    static_cast<PulseSound*>(self)->Look();
  }

  // Asks what plays now. This also finds sound that has moved to another speaker, which
  // ends its recording.
  void Look() {
    Done(pa_context_get_sink_input_info_list(context_, OnPlaying, this));
  }

  static void OnPlaying(pa_context*, const pa_sink_input_info* playing, int end,
                        void* data) {
    auto* self = static_cast<PulseSound*>(data);
    if (end != 0) {
      if (end > 0)
        self->EndOthers();
      self->seen_.clear();
      return;
    }
    self->seen_.insert(playing->index);
    if (self->recordings_.count(playing->index) != 0)
      return;
    const uint32_t process = ProcessIn(playing->proplist);
    if (process != 0) {
      self->Consider(playing->index, process);
    } else if (playing->client != PA_INVALID_INDEX) {
      self->unknown_[playing->client].insert(playing->index);
      Done(pa_context_get_client_info(self->context_, playing->client, OnClient,
                                      self));
    }
    // Without a client it comes from the sound server itself, such as an effect. Then the
    // program behind it is in the list too.
  }

  static void OnClient(pa_context*, const pa_client_info* client, int end,
                       void* data) {
    if (end != 0)
      return;
    auto* self = static_cast<PulseSound*>(data);
    const std::set<uint32_t> playing = std::move(self->unknown_[client->index]);
    self->unknown_.erase(client->index);
    for (uint32_t one : playing)
      self->Consider(one, ProcessIn(client->proplist));
  }

  // Without knowing the process, it could be the call. So it is left out.
  void Consider(uint32_t playing, uint32_t process) {
    if (process == 0 || recordings_.count(playing) != 0 ||
        IsPartOf(process, program_) != is_only_) {
      return;
    }
    const pa_sample_spec format = {PA_SAMPLE_S16NE, kRate, kChannels};
    pa_stream* stream =
        pa_stream_new(context_, "Sound of a share", &format, nullptr);
    if (stream == nullptr)
      return;
    pa_stream_set_monitor_stream(stream, playing);
    pa_stream_set_read_callback(stream, OnSound, this);
    pa_stream_set_state_callback(stream, OnRecording, this);
    pa_buffer_attr sizes;
    sizes.maxlength = sizes.tlength = sizes.prebuf = sizes.minreq =
        static_cast<uint32_t>(-1);
    sizes.fragsize = kPiece * kChannels * sizeof(int16_t);
    if (pa_stream_connect_record(
            stream, nullptr, &sizes,
            static_cast<pa_stream_flags_t>(PA_STREAM_ADJUST_LATENCY |
                                           PA_STREAM_DONT_MOVE)) < 0) {
      pa_stream_unref(stream);
      return;
    }
    recordings_[playing] = stream;
  }

  static void OnRecording(pa_stream* stream, void* data) {
    const pa_stream_state_t state = pa_stream_get_state(stream);
    if (state != PA_STREAM_FAILED && state != PA_STREAM_TERMINATED)
      return;
    auto* self = static_cast<PulseSound*>(data);
    self->End(pa_stream_get_monitor_stream(stream));
    self->TryLater();
  }

  static void OnSound(pa_stream* stream, size_t, void* data) {
    auto* self = static_cast<PulseSound*>(data);
    const void* sound = nullptr;
    size_t bytes = 0;
    while (pa_stream_readable_size(stream) > 0 &&
           pa_stream_peek(stream, &sound, &bytes) == 0 && bytes > 0) {
      // Null for a gap.
      if (sound != nullptr) {
        self->mixer_.Push(pa_stream_get_monitor_stream(stream),
                          static_cast<const int16_t*>(sound),
                          bytes / (kChannels * sizeof(int16_t)));
      }
      pa_stream_drop(stream);
    }
  }

  void EndOthers() {
    std::set<uint32_t> ended;
    for (const auto& recording : recordings_) {
      if (seen_.count(recording.first) == 0)
        ended.insert(recording.first);
    }
    for (uint32_t playing : ended)
      End(playing);
  }

  void End(uint32_t playing) {
    const auto found = recordings_.find(playing);
    if (found == recordings_.end())
      return;
    Close(found->second);
    recordings_.erase(found);
    mixer_.Remove(playing);
  }

  static void Close(pa_stream* stream) {
    pa_stream_set_state_callback(stream, nullptr, nullptr);
    pa_stream_set_read_callback(stream, nullptr, nullptr);
    pa_stream_disconnect(stream);
    pa_stream_unref(stream);
  }

  const uint32_t program_;
  const bool is_only_;
  Mixer mixer_;
  pa_threaded_mainloop* loop_ = nullptr;
  pa_context* context_ = nullptr;
  pa_time_event* later_ = nullptr;
  // By the number that the sound server gives to each thing that plays.
  std::map<uint32_t, pa_stream*> recordings_;
  std::set<uint32_t> seen_;
  // What plays without saying for which process, by its client.
  std::map<uint32_t, std::set<uint32_t>> unknown_;
};

Answer Start(std::unique_ptr<PulseSound> sound,
             std::unique_ptr<ShareSound>* started) {
  if (!sound->Start())
    return Answer::kFailed;
  *started = std::move(sound);
  return Answer::kStarted;
}

}  // namespace

Answer StartAll(Take take, std::unique_ptr<ShareSound>* started,
                uint32_t except) {
  return Start(std::make_unique<PulseSound>(std::move(take), except, false),
               started);
}

Answer StartProgram(uint32_t process, Take take,
                    std::unique_ptr<ShareSound>* started) {
  if (IsPartOf(OwnProcess(), process))
    return Answer::kIsOurs;
  return Start(std::make_unique<PulseSound>(std::move(take), process, true),
               started);
}

uint32_t ProgramOf(uint64_t window) {
  xcb_connection_t* desktop = xcb_connect(nullptr, nullptr);
  uint32_t process = 0;
  if (xcb_connection_has_error(desktop) == 0) {
    const char name[] = "_NET_WM_PID";
    xcb_intern_atom_reply_t* atom = xcb_intern_atom_reply(
        desktop, xcb_intern_atom(desktop, 1, sizeof(name) - 1, name), nullptr);
    if (atom != nullptr && atom->atom != XCB_ATOM_NONE) {
      xcb_get_property_reply_t* property = xcb_get_property_reply(
          desktop,
          xcb_get_property(desktop, 0, static_cast<xcb_window_t>(window),
                           atom->atom, XCB_ATOM_CARDINAL, 0, 1),
          nullptr);
      if (property != nullptr && property->format == 32 &&
          xcb_get_property_value_length(property) == sizeof(uint32_t)) {
        process =
            *static_cast<const uint32_t*>(xcb_get_property_value(property));
      }
      std::free(property);
    }
    std::free(atom);
  }
  xcb_disconnect(desktop);
  return process;
}

uint32_t OwnProcess() {
  return static_cast<uint32_t>(getpid());
}

}  // namespace share_sound
