// Has a stream decoded on the graphics card by a program that can do nothing else.
//
// The video comes from someone else, and a driver that reads it can have holes. So it never
// runs inside the app, which has the keys of the call. It runs in a program of its own for each
// stream, null9-decode.exe, which Windows keeps away from files, from the network and from other
// programs. README.md says how.
#pragma once

#include <cstddef>
#include <cstdint>
#include <memory>
#include <string>

namespace hw_watch {

// As NV12, valid until the next call. The program may still change what the picture shows, but
// never where it is or how large.
struct View {
  const uint8_t* y = nullptr;
  const uint8_t* uv = nullptr;
  int stride = 0;
  int width = 0;
  int height = 0;
};

enum class Answer {
  kDone,
  kNeedsKeyFrame,
  // Not for the graphics card. The processor has to decode the rest of the stream.
  kUnfit,
  // The program or the graphics card failed. The processor has to go on here, too.
  kFailed,
};

class Stream {
 public:
  virtual ~Stream() = default;

  // `view` is only filled for kDone. After kUnfit or kFailed, every answer is the same.
  virtual Answer Decode(const uint8_t* data, size_t size, View* view) = 0;

  // What went wrong, for tests and for the log. It has nothing of the stream in it.
  virtual const std::string& failure() const = 0;

  // The number that Windows gave the program.
  virtual uint32_t program() const = 0;
};

// Starts the program at this path. nullptr if it doesn't start, if Windows can't lock it in, or
// if no graphics card here decodes. This can take some tenths of a second. `mode` says which
// format it is, with the words in shared.h.
std::unique_ptr<Stream> StartStream(const std::wstring& path, std::string* failure,
                                    const std::wstring& mode = L"card");

}  // namespace hw_watch
