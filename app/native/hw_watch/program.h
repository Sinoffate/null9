// The inside of null9-decode.exe.
#pragma once

#include <string>
#include <vector>

#include "decoder.h"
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

// Answers until the app ends the program.
void Serve(const Inside& inside, Where where);

}  // namespace hw_watch
