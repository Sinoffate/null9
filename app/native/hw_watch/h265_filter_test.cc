// Checks the H.265 filter with real streams and with changed ones, on any system.
//
// h265-filter-test <folder "streams"> <folder for what the filter wrote>
#include <algorithm>
#include <cstdio>
#include <filesystem>
#include <fstream>
#include <functional>
#include <iterator>
#include <string>
#include <vector>

#include "frames.h"
#include "h265_filter.h"

namespace {

using hw_watch::Verdict;
using hw_watch::h265::Filter;
using hw_watch::h265::SafeFrame;
using Bytes = std::vector<uint8_t>;

int problems = 0;

void Expect(bool is_right, const std::string& what) {
  if (is_right) return;
  ++problems;
  std::printf("WRONG: %s\n", what.c_str());
}

std::vector<Bytes> Read(const std::filesystem::path& path) {
  std::ifstream file(path, std::ios::binary);
  const Bytes data{std::istreambuf_iterator<char>(file), {}};
  std::vector<Bytes> frames;
  for (const auto& [frame, size] : FramesOf(data.data(), data.size())) {
    frames.emplace_back(frame, frame + size);
  }
  Expect(frames.size() > 3, "reading " + path.string());
  return frames;
}

Verdict Pass(Filter* filter, const Bytes& frame, SafeFrame* safe = nullptr) {
  SafeFrame unused;
  return filter->Pass(frame.data(), frame.size(), safe ? safe : &unused);
}

// One part with this type, and as many bytes as wanted after its header.
Bytes Part(int type, size_t size, uint8_t value = 0x55) {
  Bytes part = {0, 0, 0, 1, static_cast<uint8_t>(type << 1), 1};
  part.insert(part.end(), size, value);
  return part;
}

Bytes Joined(const Bytes& a, const Bytes& b) {
  Bytes both = a;
  both.insert(both.end(), b.begin(), b.end());
  return both;
}

size_t Find(const Bytes& data, const Bytes& what) {
  const auto found = std::search(data.begin(), data.end(), what.begin(), what.end());
  return static_cast<size_t>(found - data.begin());
}

void CheckFine(const std::filesystem::path& path, const std::filesystem::path& out) {
  const std::string name = path.filename().string();
  const auto frames = Read(path);
  Filter filter;
  std::ofstream written(out / name, std::ios::binary);
  int32_t last_order = 0;
  for (const auto& frame : frames) {
    SafeFrame safe;
    if (Pass(&filter, frame, &safe) != Verdict::kGive) {
      Expect(false, name + " has to pass");
      return;
    }
    Expect(safe.is_key ? safe.order == 0 : safe.order == last_order + 1, name + ": the order");
    Expect(safe.is_key || !safe.references.empty(), name + ": the references");
    last_order = safe.order;
    written.write(reinterpret_cast<const char*>(safe.data.data()),
                  static_cast<std::streamsize>(safe.data.size()));
  }
}

void CheckRefused(const std::filesystem::path& path) {
  Filter filter;
  bool is_refused = false;
  for (const auto& frame : Read(path)) is_refused = Pass(&filter, frame) == Verdict::kUnfit;
  Expect(is_refused, path.filename().string() + " has to be refused, and to stay so");
}

// The first key frame without the part of this type.
Bytes Without(const Bytes& frame, int type) {
  const size_t begin = Find(frame, {0, 0, 1, static_cast<uint8_t>(type << 1), 1});
  Bytes rest(frame.begin() + static_cast<ptrdiff_t>(begin) + 3, frame.end());
  const size_t length = Find(rest, {0, 0, 1});
  Bytes left(frame.begin(), frame.begin() + static_cast<ptrdiff_t>(begin));
  left.insert(left.end(), rest.begin() + static_cast<ptrdiff_t>(length), rest.end());
  return left;
}

void CheckOtherSets(const std::vector<Bytes>& frames, const std::vector<Bytes>& others) {
  Filter filter;
  Pass(&filter, frames[0]);
  Expect(Pass(&filter, Without(others[0], 34)) == Verdict::kNeedsKeyFrame,
         "a new sequence without a picture set");
  Expect(Pass(&filter, frames[1]) == Verdict::kNeedsKeyFrame, "going on without a picture set");
  Expect(Pass(&filter, others[0]) == Verdict::kGive, "a new sequence");
  Expect(Pass(&filter, others[1]) == Verdict::kGive, "going on with it");

  // Sets that change without a key frame.
  const size_t slice = Find(others[0], {0, 0, 1, 20 << 1, 1});
  const size_t key_slice = std::min(slice, Find(others[0], {0, 0, 1, 19 << 1, 1}));
  const Bytes sets(others[0].begin(), others[0].begin() + static_cast<ptrdiff_t>(key_slice));
  Filter again;
  Pass(&again, frames[0]);
  Expect(Pass(&again, Joined(sets, frames[1])) == Verdict::kUnfit, "sets that change");
  Filter same;
  Pass(&same, others[0]);
  Expect(Pass(&same, Joined(sets, others[1])) == Verdict::kGive, "the same sets again");
}

// What real graphics cards write, from an RTX 4090 and the graphics in an AMD processor.
void CheckCards() {
  const struct {
    const char* name;
    const char* sets;
  } cards[] = {
      {"NVENC P1",
       "00000140010c01ffff01600000030090000003000003007b9702400000000142010101600000030090000003"
       "000003007ba003c0801107cb965d29084645d50c05a808083020000003002000000781000000014401c0f7c0"
       "cc90"},
      {"NVENC P5",
       "00000140010c01ffff01600000030090000003000003007b9702400000000142010101600000030090000003"
       "000003007ba003c0801107cb965d29084645ff8c05a808083020000003002000000781000000014401c0937c"
       "0cc9"},
      {"NVIDIA through Media Foundation",
       "00000140010c01ffff21600000030090000003000003007bac09000000014201012160000003009000000300"
       "0003007ba003c0801107cb96b4a421192e3014200000a080000003008000001e04000000014401c0f7c0cc90"},
      {"AMD through Media Foundation",
       "00000140010c01ffff016000000300b000000300000300782c0900000001420101016000000300b000000300"
       "00030078a003c0801107cbcb92429592e3ff000100016a02020a08000003000800000301e620000000014401"
       "e0f7c04c90"},
  };
  for (const auto& card : cards) {
    Bytes sets;
    for (const char* at = card.sets; *at; at += 2) {
      sets.push_back(static_cast<uint8_t>(std::stoi(std::string(at, 2), nullptr, 16)));
    }
    // A key frame with nothing special. The sets decide whether up to two more zeros belong to
    // its header.
    int passed = 0;
    for (const uint8_t end : {0xc0, 0xa0, 0x90}) {
      Bytes slice = {0, 0, 0, 1, 20 << 1, 1, 0xac, end};
      slice.insert(slice.end(), 20, 0x55);
      Filter filter;
      SafeFrame safe;
      if (Pass(&filter, Joined(sets, slice), &safe) != Verdict::kGive) continue;
      ++passed;
      Expect(safe.shape.width == 1920 && safe.shape.height == 1080, "the size of a card's video");
    }
    Expect(passed == 1, std::string("what a card writes has to pass: ") + card.name);
  }
}

void CheckChanged(const std::vector<Bytes>& frames) {
  const auto after_key = [&](const Bytes& frame) {
    Filter filter;
    Expect(Pass(&filter, frames[0]) == Verdict::kGive, "a key frame");
    return Pass(&filter, frame);
  };
  {
    Filter filter;
    Expect(Pass(&filter, frames[1]) == Verdict::kNeedsKeyFrame, "beginning in the middle");
    Expect(Pass(&filter, frames[0]) == Verdict::kGive, "a key frame after that");
  }
  {
    Filter filter;
    Pass(&filter, frames[0]);
    Pass(&filter, frames[1]);
    Expect(Pass(&filter, frames[3]) == Verdict::kNeedsKeyFrame, "a frame that got lost");
    Expect(Pass(&filter, frames[4]) == Verdict::kNeedsKeyFrame, "the frame after that");
    Expect(Pass(&filter, frames[0]) == Verdict::kGive, "a key frame after a loss");
    Expect(Pass(&filter, frames[1]) == Verdict::kGive, "going on after a loss");
  }
  Expect(after_key(frames[1]) == Verdict::kGive, "the second frame");
  {
    Filter filter;
    Pass(&filter, frames[0]);
    Pass(&filter, frames[1]);
    Expect(Pass(&filter, frames[1]) == Verdict::kUnfit, "the same frame twice");
  }

  // Parts that no decoder needs. They go no further, whatever is in them.
  for (const int type : {32, 35, 38, 39, 40}) {
    const Bytes extra = Part(type, 40);
    Filter filter;
    SafeFrame safe;
    Expect(Pass(&filter, Joined(extra, frames[0]), &safe) == Verdict::kGive, "an extra part");
    Expect(Find(safe.data, Bytes(40, 0x55)) == safe.data.size(), "an extra part goes no further");
  }
  // All that must not come.
  for (int type = 0; type < 64; ++type) {
    if (type <= 1 || type == 19 || type == 20 || (type >= 32 && type <= 35) ||
        (type >= 38 && type <= 40)) {
      continue;
    }
    Expect(after_key(Joined(Part(type, 40), frames[1])) == Verdict::kUnfit,
           "a part of type " + std::to_string(type));
  }
  for (const size_t at : {size_t{4}, size_t{5}}) {
    // Another layer, or one that could be left out.
    Bytes frame = frames[1];
    frame[at] = static_cast<uint8_t>(at == 4 ? frame[at] | 1 : 2);
    Expect(after_key(frame) == Verdict::kUnfit, "another layer");
  }

  // The media library leaves the first 255 bytes readable at most.
  const size_t slice = Find(frames[1], {0, 0, 1, 1 << 1, 1}) + 5;
  const auto start = [&](size_t size) {
    return after_key(Joined(Part(39, size - slice - 6), frames[1]));
  };
  Expect(start(255) == Verdict::kGive, "a start of 255 bytes");
  Expect(start(256) == Verdict::kUnfit, "a start of 256 bytes");

  Expect(after_key({}) == Verdict::kUnfit, "nothing");
  Expect(after_key(Part(39, 40)) == Verdict::kUnfit, "a frame without a picture");
  Expect(after_key(Bytes(frames[1].begin(), frames[1].begin() + 8)) == Verdict::kUnfit,
         "a frame that ends too early");
}

}  // namespace

int main(int count, char** arguments) {
  if (count != 3) return 2;
  const std::filesystem::path streams = arguments[1];
  const std::filesystem::path out = arguments[2];
  int fine = 0;
  int refused = 0;
  for (const auto& entry : std::filesystem::directory_iterator(streams / "fine")) {
    CheckFine(entry.path(), out);
    ++fine;
  }
  for (const auto& entry : std::filesystem::directory_iterator(streams / "refused")) {
    CheckRefused(entry.path());
    ++refused;
  }
  Expect(fine > 0 && refused > 0, "finding the streams");
  CheckChanged(Read(streams / "fine" / "simple.h265"));
  CheckCards();
  CheckOtherSets(Read(streams / "fine" / "simple.h265"), Read(streams / "fine" / "plain.h265"));
  std::printf("%d streams pass, %d are refused, %d problems\n", fine, refused, problems);
  return problems ? 1 : 0;
}
