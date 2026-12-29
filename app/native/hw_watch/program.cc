#include <windows.h>

#include "program.h"

#include <objbase.h>

#include <algorithm>
#include <cstring>
#include <cwchar>
#include <exception>

#include "failure.h"

namespace hw_watch {

namespace {

HANDLE HandleFrom(const wchar_t* text) {
  return reinterpret_cast<HANDLE>(static_cast<uintptr_t>(std::wcstoull(text, nullptr, 16)));
}

void Fail(Shared* shared, const Failure& failure) {
  shared->failure = failure.code;
  strncpy_s(shared->failed_at, failure.where, _TRUNCATE);
  shared->reply = static_cast<uint32_t>(Reply::kFailed);
}

// Rows of the part to show, one after another.
void Copy(const Planes& planes, const Shape& shape, uint8_t* to) {
  const size_t row = static_cast<size_t>(RowBytes(shape.width));
  const auto copy = [&](const uint8_t* from, int top, int rows) {
    for (int y = top; y < top + rows; ++y, to += row) {
      std::memcpy(to, from + static_cast<size_t>(y) * planes.stride + shape.left, row);
    }
  };
  copy(planes.y, shape.top, shape.height);
  copy(planes.uv, shape.top / 2, (shape.height + 1) / 2);
}

void Answer(Shared* shared, Filter* filter, Decoder* decoder) {
  const uint32_t size = shared->frame_size;
  SafeFrame frame;
  const Verdict verdict =
      size > kLargestFrame ? Verdict::kUnfit : filter->Pass(shared->frame, size, &frame);
  switch (verdict) {
    case Verdict::kNeedsKeyFrame:
      shared->reply = static_cast<uint32_t>(Reply::kNeedsKeyFrame);
      return;
    case Verdict::kUnfit:
      shared->reply = static_cast<uint32_t>(Reply::kUnfit);
      return;
    case Verdict::kGive:
      break;
  }
  decoder->Decode(frame,
                  [&](const Planes& planes) { Copy(planes, frame.shape, shared->picture); });
  shared->width = frame.shape.width;
  shared->height = frame.shape.height;
  shared->reply = static_cast<uint32_t>(Reply::kDone);
}

}  // namespace

bool Enter(int count, wchar_t** arguments, Inside* inside, std::wstring* mode) {
  if (count != 5) return false;
  inside->wake_program = HandleFrom(arguments[2]);
  inside->wake_app = HandleFrom(arguments[3]);
  inside->shared = static_cast<Shared*>(MapViewOfFile(
      HandleFrom(arguments[1]), FILE_MAP_READ | FILE_MAP_WRITE, 0, 0, sizeof(Shared)));
  *mode = arguments[4];
  return inside->shared != nullptr;
}

void Serve(const Inside& inside, Where where) {
  Shared* const shared = inside.shared;
  Filter filter;
  std::unique_ptr<Decoder> decoder;
  try {
    Check(CoInitializeEx(nullptr, COINIT_MULTITHREADED), "CoInitializeEx");
    decoder = OpenDecoder(where);
    shared->reply = static_cast<uint32_t>(Reply::kDone);
    for (;;) {
      if (!SetEvent(inside.wake_app)) return;
      if (WaitForSingleObject(inside.wake_program, INFINITE) != WAIT_OBJECT_0) return;
      Answer(shared, &filter, decoder.get());
    }
  } catch (const Failure& failure) {
    Fail(shared, failure);
  } catch (const std::exception&) {
    Fail(shared, {E_OUTOFMEMORY, "memory"});
  }
  SetEvent(inside.wake_app);
  // The app ends the program now. Letting go of a broken driver could hang or crash.
  Sleep(INFINITE);
}

}  // namespace hw_watch
