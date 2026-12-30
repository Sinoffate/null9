// Tests av1_frames.h with made-up frames, and with those of real encoders in samples/.
#include "av1_frames.h"

#include <cstdio>
#include <fstream>
#include <iterator>
#include <string>

namespace {

using null9::Bytes;
using null9::Gate;
using null9::Unwrap;
using null9::Wrap;
using Data = std::vector<uint8_t>;

int problems = 0;

void Expect(bool is_right, const std::string& what) {
  if (is_right) return;
  ++problems;
  std::printf("WRONG: %s\n", what.c_str());
}

Bytes Of(const Data& data) { return {data.data(), data.size()}; }

bool Unwraps(const Data& data) { return Unwrap(Of(data)).has_value(); }

void TestWrapping() {
  Expect(Wrap(Of({7, 8, 9}), true) == Data{0x0a, 1, 0, 0x32, 4, 0x10, 7, 8, 9}, "a key frame");
  Expect(Wrap(Of({7, 8, 9}), false) == Data{0x32, 4, 0x30, 7, 8, 9}, "another frame");
  // Around the sizes where the length takes another byte.
  for (const size_t size : {1, 2, 126, 127, 128, 16382, 16383, 16384, 2097151, 3000000}) {
    Data frame(size);
    for (size_t i = 0; i < size; ++i) frame[i] = static_cast<uint8_t>(i * 31 + 5);
    for (const bool is_key : {true, false}) {
      const Data wrapped = Wrap(Of(frame), is_key);
      const auto inner = Unwrap(Of(wrapped));
      Expect(inner && Data(inner->data, inner->data + inner->size) == frame,
             "a frame has to come out as it went in, with " + std::to_string(size) + " bytes");
    }
  }
}

void TestRefusals() {
  for (const bool is_key : {true, false}) {
    const Data right = Wrap(Of(Data(300, 9)), is_key);
    Expect(Unwraps(right), "the frame that the others are made from");
    for (size_t size = 0; size < right.size(); ++size) {
      Expect(!Unwraps(Data(right.begin(), right.begin() + static_cast<std::ptrdiff_t>(size))),
             "a frame that is cut off");
    }
    Data longer = right;
    longer.push_back(0);
    Expect(!Unwraps(longer), "a frame with something behind it");
    // Every other value of every byte that we write.
    for (size_t at = 0; at < right.size() - 300; ++at) {
      for (int change = 1; change < 256; ++change) {
        Data wrong = right;
        wrong[at] = static_cast<uint8_t>(wrong[at] ^ change);
        Expect(!Unwraps(wrong), "another byte " + std::to_string(at));
      }
    }
  }
  Expect(!Unwraps({0x32, 1, 0x30}), "nothing inside");
  Expect(!Unwraps({0x32, 0x83, 0, 0x30, 1, 2}), "a length with more bytes than it needs");
  Expect(!Unwraps({0x32, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 1}), "an endless length");
}

// The frames of a file, without the units that mark where each begins.
std::vector<Data> Read(const std::string& name) {
  std::ifstream file(SAMPLES + name + ".obu", std::ios::binary);
  const Data data((std::istreambuf_iterator<char>(file)), {});
  std::vector<Data> frames;
  size_t at = 0;
  while (at < data.size()) {
    const size_t start = at++;
    const auto length = null9::av1::ReadLength(Of(data), &at);
    if (!length || *length > data.size() - at) break;
    at += *length;
    constexpr uint8_t kDelimiter = 2;
    if (data[start] >> 3 == kDelimiter) {
      frames.emplace_back();
    } else if (!frames.empty()) {
      frames.back().insert(frames.back().end(), data.begin() + static_cast<std::ptrdiff_t>(start),
                           data.begin() + static_cast<std::ptrdiff_t>(at));
    }
  }
  Expect(frames.size() > 1, name + " has to have frames");
  return frames;
}

size_t Passed(const std::vector<Data>& frames) {
  Gate gate;
  size_t count = 0;
  for (const Data& frame : frames) count += gate.Pass(Of(frame));
  return count;
}

void TestGate() {
  for (const char* name : {"good_libaom", "good_svt", "good_rav1e"}) {
    const auto frames = Read(name);
    Expect(Passed(frames) == frames.size(), std::string(name) + " has to pass");
    Gate late;
    Expect(!late.Pass(Of(frames.back())), "a frame before any key frame");
    Data twice = frames.front();
    twice.insert(twice.end(), frames.back().begin(), frames.back().end());
    Expect(!Gate().Pass(Of(twice)), "two frames in one");
    // The header of a video, and then one of a size that it does not allow, or cut off.
    for (size_t size = 0; size < frames.front().size(); ++size) {
      Data part = frames.front();
      part.resize(size);
      Expect(!Gate().Pass(Of(part)), "a key frame that is cut off");
    }
  }
  for (const char* name : {"bad_ten_bits", "bad_full_colors", "bad_gray", "bad_too_wide"}) {
    Expect(Passed(Read(name)) == 0, std::string(name) + " must not pass");
  }
  const auto hidden = Read("bad_hidden_frames");
  Expect(Passed(hidden) < hidden.size(), "frames that are not shown must not pass");
  Expect(!Gate().Pass(Of({})), "nothing at all");
}

}  // namespace

int main() {
  TestWrapping();
  TestRefusals();
  TestGate();
  std::printf(problems ? "%d things are wrong.\n" : "Everything is right.\n", problems);
  return problems ? 1 : 0;
}
