// null9-decode.exe decodes one stream for the app, on the graphics card. The app starts it.
#include <windows.h>

#include "program.h"

int WINAPI wWinMain(HINSTANCE, HINSTANCE, PWSTR, int) {
  hw_watch::Inside inside = {};
  std::wstring mode;
  if (!hw_watch::Enter(__argc, __wargv, &inside, &mode)) return 1;
  if (mode == L"card") hw_watch::Serve(inside, hw_watch::Where::kCard);
#ifdef NULL9_DECODE_TEST
  if (mode == L"processor") hw_watch::Serve(inside, hw_watch::Where::kProcessor);
#endif
  return 1;
}
