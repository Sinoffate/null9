// The plain functions through which mod.rs uses share_sound.
#include <cstdint>
#include <memory>

#include "share_sound.h"

namespace {

// As in mod.rs.
using TakeSound = void (*)(void* context, const int16_t* samples);

}  // namespace

// Records everything but the program `except` and what it started, or with a `window`, only
// what the program behind that plays. `context` must stay as long as it runs. Returns one of
// the answers in share_sound.h, and sets `started` only for the first of them.
extern "C" int32_t null9_recorder_start(uint64_t window, uint32_t except,
                                        TakeSound take, void* context,
                                        share_sound::ShareSound** started) {
  using share_sound::Answer;
  const share_sound::Take give = [take, context](const int16_t* samples) {
    take(context, samples);
  };
  std::unique_ptr<share_sound::ShareSound> sound;
  Answer answer;
  if (window == 0) {
    answer = share_sound::StartAll(give, &sound, except);
  } else {
    const uint32_t program = share_sound::ProgramOf(window);
    answer = program == 0 ? Answer::kUnknownWindow
                          : share_sound::StartProgram(program, give, &sound);
  }
  *started = sound.release();
  return static_cast<int32_t>(answer);
}

// Nothing is taken any more once this returns.
extern "C" void null9_recorder_stop(share_sound::ShareSound* sound) {
  delete sound;
}
