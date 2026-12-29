#pragma once

#include <windows.h>

namespace hw_watch {

// Thrown when Windows or a driver refuses something.
struct Failure {
  HRESULT code;
  const char* where;
};

inline void Check(HRESULT code, const char* where) {
  if (FAILED(code)) throw Failure{code, where};
}

}  // namespace hw_watch
