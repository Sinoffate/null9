// Reads the words in grey pictures with Tesseract, for the trial. Usage:
// reader-tesseract [--page 11] [--scale 2] [--limit ms] [--language eng] [--flip] [--threshold 0]
//                  [--ticks] <folder with models> <picture.pgm>...
// Prints one line of JSON for each picture, and one for the whole run.
#include <allheaders.h>
#include <tesseract/baseapi.h>
#include <tesseract/ocrclass.h>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <memory>
#include <stdexcept>
#include <string>
#include <thread>
#include <vector>

#ifdef _WIN32
#include <windows.h>
#include <psapi.h>
#endif

using Clock = std::chrono::steady_clock;

struct Options {
  int page = 3, limit = 0;
  float scale = 1;
  bool flip = false, ticks = false;
  std::string language = "eng", threshold = "0", models;
  std::vector<std::string> files;
};

struct Free {
  void operator()(Pix* p) const { pixDestroy(&p); }
};
using Picture = std::unique_ptr<Pix, Free>;

long long since(Clock::time_point begin) {
  return std::chrono::duration_cast<std::chrono::milliseconds>(Clock::now() - begin).count();
}

std::string json(const std::string& text) {
  std::string out = "\"";
  for (unsigned char c : text) {
    if (c == '"' || c == '\\') {
      out += '\\';
      out += static_cast<char>(c);
    } else if (c < ' ') {
      char code[8];
      std::snprintf(code, sizeof code, "\\u%04x", c);
      out += code;
    } else {
      out += static_cast<char>(c);
    }
  }
  return out + "\"";
}

// Reads a grey picture ("P5"). Wrong sizes are refused before Leptonica sees them.
Picture open(const std::string& path) {
  std::ifstream file(path, std::ios::binary);
  std::string kind;
  long width = 0, height = 0, depth = 0;
  file >> kind >> width >> height >> depth;
  file.get();
  if (!file || kind != "P5") throw std::runtime_error("not a grey picture");
  if (depth != 255 || width <= 0 || height <= 0 || width > 16384 || height > 16384)
    throw std::runtime_error("a size or depth we don't read");
  std::vector<unsigned char> row(static_cast<size_t>(width));
  Picture picture(pixCreate(static_cast<int>(width), static_cast<int>(height), 8));
  if (!picture) throw std::runtime_error("no memory for the picture");
  for (long y = 0; y < height; y++) {
    if (!file.read(reinterpret_cast<char*>(row.data()), width)) throw std::runtime_error("the picture is cut short");
    l_uint32* line = pixGetData(picture.get()) + y * pixGetWpl(picture.get());
    for (long x = 0; x < width; x++) SET_DATA_BYTE(line, x, row[static_cast<size_t>(x)]);
  }
  return picture;
}

void work(const Options& options) {
  auto begin = Clock::now();
  tesseract::TessBaseAPI engine;
  if (engine.Init(options.models.c_str(), options.language.c_str(), tesseract::OEM_LSTM_ONLY))
    throw std::runtime_error("the models don't load");
  engine.SetPageSegMode(static_cast<tesseract::PageSegMode>(options.page));
  engine.SetVariable("thresholding_method", options.threshold.c_str());
  engine.SetVariable("debug_file", "/dev/null");
  std::printf("{\"loaded_ms\":%lld}\n", since(begin));
  for (const auto& file : options.files) {
    begin = Clock::now();
    try {
      Picture picture = open(file);
      if (options.scale != 1) {
        picture.reset(pixScale(picture.get(), options.scale, options.scale));
        if (!picture) throw std::runtime_error("can't make it larger");
      }
      // Tesseract was made for dark letters on light paper.
      if (options.flip) {
        l_float32 mean = 0;
        pixGetAverageMasked(picture.get(), nullptr, 0, 0, 4, L_MEAN_ABSVAL, &mean);
        if (mean < 128) pixInvert(picture.get(), picture.get());
      }
      engine.SetImage(picture.get());
      engine.SetSourceResolution(options.scale > 1 ? 150 : 96);
      tesseract::ETEXT_DESC monitor;
      if (options.limit) monitor.set_deadline_msecs(options.limit);
      bool failed = engine.Recognize(&monitor) != 0;
      bool cut = options.limit && monitor.deadline_exceeded();
      if (failed && !cut) throw std::runtime_error("reading failed");
      std::unique_ptr<char[]> text(engine.GetUTF8Text());
      std::printf("{\"file\":%s,\"ms\":%lld,\"cut\":%s,\"text\":%s}\n", json(file).c_str(), since(begin),
                  cut ? "true" : "false", json(text ? text.get() : "").c_str());
    } catch (const std::exception& e) {
      std::printf("{\"file\":%s,\"ms\":%lld,\"error\":%s}\n", json(file).c_str(), since(begin), json(e.what()).c_str());
    }
    engine.Clear();
  }
}

// The most memory this program ever had, as the system counts it.
long long peak_kb() {
#ifdef _WIN32
  PROCESS_MEMORY_COUNTERS counters{};
  GetProcessMemoryInfo(GetCurrentProcess(), &counters, sizeof counters);
  return static_cast<long long>(counters.PeakWorkingSetSize / 1024);
#else
  std::ifstream status("/proc/self/status");
  for (std::string line; std::getline(status, line);)
    if (line.rfind("VmHWM:", 0) == 0) return std::atoll(line.c_str() + 6);
  return 0;
#endif
}

int main(int count, char** args) {
  Options options;
  int i = 1;
  for (; i < count && std::string(args[i]).rfind("--", 0) == 0; i++) {
    std::string name = args[i];
    if (name == "--flip") { options.flip = true; continue; }
    if (name == "--ticks") { options.ticks = true; continue; }
    if (++i >= count) return 2;
    if (name == "--page") options.page = std::atoi(args[i]);
    else if (name == "--scale") options.scale = static_cast<float>(std::atof(args[i]));
    else if (name == "--limit") options.limit = std::atoi(args[i]);
    else if (name == "--language") options.language = args[i];
    else if (name == "--threshold") options.threshold = args[i];
    else return 2;
  }
  if (i >= count) return 2;
  options.models = args[i++];
  options.files.assign(args + i, args + count);
  setMsgSeverity(L_SEVERITY_NONE);

  std::atomic<bool> done{false};
  int result = 0;
  std::thread worker([&] {
    try {
      work(options);
    } catch (const std::exception& e) {
      std::fprintf(stderr, "%s\n", e.what());
      result = 1;
    }
    done = true;
  });
  // Stands in for an app that draws 60 pictures a second while the other thread reads.
  int all = 0, late = 0;
  long long worst = 0;
  while (options.ticks && !done) {
    auto begin = Clock::now();
    std::this_thread::sleep_for(std::chrono::milliseconds(16));
    long long over = std::max(0LL, since(begin) - 16);
    worst = std::max(worst, over);
    late += over > 8;
    all++;
  }
  worker.join();
  std::printf("{\"ticks\":%d,\"late\":%d,\"worst_ms\":%lld,\"peak_kb\":%lld}\n", all, late, worst, peak_kb());
  return result;
}
