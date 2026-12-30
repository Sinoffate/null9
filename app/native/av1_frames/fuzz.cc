// Tries av1_frames.h with random input. See the README.
#include <cstdlib>

#include "av1_frames.h"

using null9::Bytes;

extern "C" int LLVMFuzzerTestOneInput(const uint8_t* data, size_t size) {
  if (size == 0) return 0;
  const Bytes input{data + 1, size - 1};

  if (const auto inner = null9::Unwrap(input)) {
    // Only what Wrap writes may come through.
    const auto again = null9::Wrap(*inner, input.data[0] == null9::av1::kStart[0]);
    if (again != std::vector<uint8_t>(input.data, input.data + input.size)) std::abort();
  }

  // Two frames of a video, because the second depends on what the first said.
  const size_t first = input.size * data[0] / 255;
  null9::Gate gate;
  gate.Pass({input.data, first});
  gate.Pass({input.data + first, input.size - first});
  if (gate.Pass({input.data, 0})) std::abort();

  const auto wrapped = null9::Wrap(input, data[0] & 1);
  const auto inner = null9::Unwrap({wrapped.data(), wrapped.size()});
  if (inner.has_value() != (input.size > 0) || (inner && inner->size != input.size)) std::abort();
  return 0;
}
