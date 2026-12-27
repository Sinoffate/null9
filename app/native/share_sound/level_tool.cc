// Only for the trial. "play FILE" plays 3000 Hz and writes its process there. "watch PROCESS
// NAME" prints how loud that program is, every second.
#include <windows.h>

#include <mmsystem.h>

#include <atomic>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <memory>
#include <string>
#include <vector>

#include "mixer.h"

using namespace share_sound;

int main(int count, char** words) {
  if (count == 3 && std::string(words[1]) == "play") {
    std::vector<int16_t> tone(kRate / 10 * kChannels);
    for (size_t i = 0; i < tone.size(); i++)
      tone[i] = static_cast<int16_t>(6000 * std::sin(2 * 3.14159265358979 * 3000 * static_cast<double>(i / 2) / kRate));
    WAVEFORMATEX format = {WAVE_FORMAT_PCM, kChannels, kRate, kRate * 4, 4, 16, 0};
    HWAVEOUT device = nullptr;
    WAVEHDR header = {};
    if (waveOutOpen(&device, WAVE_MAPPER, &format, 0, 0, 0) != MMSYSERR_NOERROR) return 1;
    header.lpData = reinterpret_cast<LPSTR>(tone.data());
    header.dwBufferLength = static_cast<DWORD>(tone.size() * 2);
    header.dwFlags = WHDR_BEGINLOOP | WHDR_ENDLOOP;
    header.dwLoops = 0xffffffff;
    waveOutPrepareHeader(device, &header, sizeof(header));
    waveOutWrite(device, &header, sizeof(header));
    std::ofstream(words[2]) << GetCurrentProcessId();
    Sleep(INFINITE);
  }
  if (count != 4) return 1;
  static std::atomic<int> peak{0};
  std::unique_ptr<ShareSound> share;
  const Answer answer = StartProgram(static_cast<uint32_t>(std::atoi(words[2])), [](const int16_t* sound) {
    for (size_t i = 0; i < kPiece * kChannels; i++)
      if (std::abs(sound[i]) > peak) peak = std::abs(sound[i]);
  }, &share);
  std::printf("%s: answer %d\n", words[3], static_cast<int>(answer));
  for (;;) {
    Sleep(1000);
    SYSTEMTIME now;
    GetSystemTime(&now);
    std::printf("%02d:%02d:%02d %s %d\n", now.wHour, now.wMinute, now.wSecond, words[3], peak.exchange(0));
    std::fflush(stdout);
  }
}
