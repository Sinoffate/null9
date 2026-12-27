// The sound of this computer for a shared screen or window, without the sound of Null9.
//
// Null9 plays the call. If a share sent that too, everyone who watches would hear themselves.
// So this leaves out everything that Null9 and the programs it started play. For a window, it
// takes only what that window's program plays.
#pragma once

#include <cstddef>
#include <cstdint>
#include <functional>
#include <memory>

namespace share_sound {

constexpr int kRate = 48000;
constexpr size_t kChannels = 2;
// Samples of each channel in 10 ms.
constexpr size_t kPiece = kRate / 100;

// Gets 10 ms of sound, kPiece samples for each of the two channels in turn. It comes 100
// times a second, also while nothing plays, and always from the same thread.
using Take = std::function<void(const int16_t* samples)>;

// Dart has the same list, in lib/call/share_sound.dart.
enum class Answer : int32_t {
  kStarted = 0,
  // This system can't do it, or something is wrong with its sound.
  kFailed = 1,
  // The window's program can't be told apart from Null9. It is Null9 itself, or it started
  // Null9, such as the desktop.
  kIsOurs = 2,
  // The window has gone, or does not say whose it is.
  kUnknownWindow = 3,
};

// Runs until it is destroyed. Then `take` is not called any more.
class ShareSound {
 public:
  virtual ~ShareSound() = default;
};

// All sound but that of the program `except` and of what it started. That is Null9 itself,
// and only tests name another one.
Answer StartAll(Take take, std::unique_ptr<ShareSound>* started,
                uint32_t except);
// Only the sound of the program `process` and of what it started.
Answer StartProgram(uint32_t process, Take take,
                    std::unique_ptr<ShareSound>* started);
// The program that shows a window: an HWND on Windows, and an X11 window on Linux. 0 if
// that is unknown.
uint32_t ProgramOf(uint64_t window);

uint32_t OwnProcess();

}  // namespace share_sound
