// Writes what the computer plays, for some seconds. Usage: record <seconds> <file>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <thread>
#include "share_sound.h"
int main(int, char** argv) {
  FILE* f = fopen(argv[2], "wb");
  std::unique_ptr<share_sound::ShareSound> s;
  auto a = share_sound::StartAll([f](const int16_t* x) { fwrite(x, 4, share_sound::kPiece, f); }, &s, share_sound::OwnProcess());
  printf("recorder %d\n", (int)a);
  std::this_thread::sleep_for(std::chrono::seconds(atoi(argv[1])));
  s.reset(); fclose(f);
}
