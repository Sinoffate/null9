// The inside of null9-decode.exe.
#pragma once

#include <windows.h>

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

// Answers until the app ends the program. `mode` is one of the words in shared.h. Returns at
// once if it is none of them.
void Serve(const Inside& inside, const std::wstring& mode);

}  // namespace hw_watch
