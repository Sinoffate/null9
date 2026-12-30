// The inside of null9-decode.exe.
#pragma once

#include <windows.h>

#include <memory>
#include <string>

#include "shared.h"

namespace hw_watch {

// What the app hands to the program: the memory and the two events, and nothing else.
struct Inside {
  HANDLE wake_program;
  HANDLE wake_app;
  Shared* shared;
};

// Finds these in the arguments that Stream gives. `mode` says what else it was told. False if
// somebody else started the program.
bool Enter(int count, wchar_t** arguments, Inside* inside, std::wstring* mode);

// One stream, in one format.
class Viewer {
 public:
  virtual ~Viewer() = default;

  // Takes the frame from the memory, and puts the answer there. Throws Failure if the card or
  // its driver can't do it.
  virtual void Respond(Shared* shared) = 0;
};

// `mode` is one of the words in shared.h. nullptr if it is none of them.
std::unique_ptr<Viewer> OpenViewer(const std::wstring& mode);

// Answers until the app ends the program. Returns at once if it
// doesn't know the mode.
void Serve(const Inside& inside, const std::wstring& mode);

}  // namespace hw_watch
