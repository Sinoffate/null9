// Gives a grey picture to Tesseract, and each word that it finds back. Runs in the locked
// program only.
#include <allheaders.h>
#include <tesseract/baseapi.h>
#include <tesseract/resultiterator.h>

#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <memory>
#include <string>
#include <vector>

namespace {

struct Free {
  void operator()(Pix* pix) const { pixDestroy(&pix); }
};
using Picture = std::unique_ptr<Pix, Free>;

struct Language {
  const char* name;
  const char* data;
  size_t size;
};

// Tesseract asks for its data without saying who asks, so this has to be reachable for all.
const Language* languages = nullptr;
size_t language_count = 0;
// Stays until the program ends.
tesseract::TessBaseAPI* engine = nullptr;

// Stands in for all files. Tesseract asks for "<folder><name>.traineddata".
bool load(const char* path, std::vector<char>* data) {
  std::string file(path);
  file = file.substr(file.find_last_of("/\\") + 1);
  for (size_t i = 0; i < language_count; i++) {
    if (file == std::string(languages[i].name) + ".traineddata") {
      data->assign(languages[i].data, languages[i].data + languages[i].size);
      return true;
    }
  }
  return false;
}

Picture take(const uint8_t* pixels, int width, int height) {
  Picture picture(pixCreateNoInit(width, height, 8));
  if (!picture) return nullptr;
  for (int y = 0; y < height; y++) {
    l_uint32* line = pixGetData(picture.get()) + static_cast<size_t>(y) * pixGetWpl(picture.get());
    // In a loop of its own, because Leptonica turns the bytes of each four around.
    for (int x = 0; x < width; x++) SET_DATA_BYTE(line, x, pixels[x]);
    pixels += width;
  }
  return picture;
}

// Tesseract was made for dark letters on light paper.
bool is_dark(Pix* picture) {
  l_float32 mean = 0;
  return pixGetAverageMasked(picture, nullptr, 0, 0, 4, L_MEAN_ABSVAL, &mean) == 0 && mean < 128;
}

}  // namespace

extern "C" {

using Word = void (*)(void* to, const char* text, size_t size, float confidence, bool starts_line);

// Before anything else, so that a crash shows no window and keeps no picture.
void null9_be_silent() {
#ifdef _WIN32
  _set_abort_behavior(0, _WRITE_ABORT_MSG | _CALL_REPORTFAULT);
#endif
  setMsgSeverity(L_SEVERITY_NONE);
}

// Gets Tesseract ready, before the lock and any picture, because it looks for its folder. False
// if it can't read all of these languages.
bool null9_load(const Language* given, size_t count) {
  try {
    languages = given;
    language_count = count;
    std::string names;
    for (size_t i = 0; i < count; i++) names += (i ? "+" : "") + std::string(given[i].name);
    // The first text is a folder that doesn't exist. All data comes from `load`.
    engine = new tesseract::TessBaseAPI;
    if (engine->Init("null9/", 0, names.c_str(), tesseract::OEM_LSTM_ONLY, nullptr, 0, nullptr,
                     nullptr, false, load))
      return false;
    // It goes on without a language that it can't load.
    std::vector<std::string> loaded;
    engine->GetLoadedLanguagesAsVector(&loaded);
    return loaded.size() == count;
  } catch (...) {
    return false;
  }
}

// Calls `word` for each word, from top to bottom. False if something went wrong. Then what came
// before must not be used either.
bool null9_read(const uint8_t* pixels, int width, int height, float scale, Word word, void* to) {
  try {
    Picture picture = take(pixels, width, height);
    if (!picture) return false;
    if (scale > 1) {
      picture.reset(pixScale(picture.get(), scale, scale));
      if (!picture) return false;
    }
    if (is_dark(picture.get()) && !pixInvert(picture.get(), picture.get())) return false;

    // Finds text anywhere, in no order. The parts of a screen are no page of a book.
    engine->SetPageSegMode(tesseract::PSM_SPARSE_TEXT);
    engine->SetImage(picture.get());
    engine->SetSourceResolution(scale > 1 ? 150 : 96);
    if (engine->Recognize(nullptr) != 0) return false;

    std::unique_ptr<tesseract::ResultIterator> found(engine->GetIterator());
    if (!found) return true;
    do {
      std::unique_ptr<char[]> text(found->GetUTF8Text(tesseract::RIL_WORD));
      if (text)
        word(to, text.get(), std::strlen(text.get()), found->Confidence(tesseract::RIL_WORD),
             found->IsAtBeginningOf(tesseract::RIL_TEXTLINE));
    } while (found->Next(tesseract::RIL_WORD));
    return true;
  } catch (...) {
    return false;
  }
}

}  // extern "C"
