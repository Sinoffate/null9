// Only for the tests of hw_share and hw_watch.
#pragma once

#include <windows.h>

#include <pdh.h>
#include <pdhmsg.h>

#include <algorithm>
#include <cstdint>
#include <string>
#include <vector>

namespace hw_share {

// How busy a program keeps the graphics card's part for video, as Windows measures it.
// This is what the Task Manager shows.
class VideoPart {
 public:
  explicit VideoPart(DWORD program = GetCurrentProcessId()) : program_(program) {
    if (PdhOpenQueryW(nullptr, 0, &query_) != ERROR_SUCCESS) return;
    if (PdhAddEnglishCounterW(query_, L"\\GPU Engine(*)\\Utilization Percentage", 0,
                              &counter_) != ERROR_SUCCESS) {
      counter_ = nullptr;
      return;
    }
    PdhCollectQueryData(query_);
  }
  ~VideoPart() {
    if (query_) PdhCloseQuery(query_);
  }
  VideoPart(const VideoPart&) = delete;
  VideoPart& operator=(const VideoPart&) = delete;

  // In percent since the last call, or below 0 if Windows does not say.
  double Busy() {
    if (!counter_ || PdhCollectQueryData(query_) != ERROR_SUCCESS) return -1;
    DWORD bytes = 0;
    DWORD count = 0;
    if (PdhGetFormattedCounterArrayW(counter_, PDH_FMT_DOUBLE, &bytes, &count, nullptr) !=
        static_cast<PDH_STATUS>(PDH_MORE_DATA)) {
      return -1;
    }
    std::vector<uint8_t> space(bytes);
    auto* const items = reinterpret_cast<PDH_FMT_COUNTERVALUE_ITEM_W*>(space.data());
    if (PdhGetFormattedCounterArrayW(counter_, PDH_FMT_DOUBLE, &bytes, &count, items) !=
        ERROR_SUCCESS) {
      return -1;
    }
    const std::wstring ours = L"pid_" + std::to_wstring(program_) + L"_";
    double busy = -1;
    for (DWORD i = 0; i < count; ++i) {
      const std::wstring name = items[i].szName;
      if (name.find(ours) != 0 || name.find(L"engtype_Video") == std::wstring::npos) continue;
      if (items[i].FmtValue.CStatus != ERROR_SUCCESS) continue;
      busy = std::max(busy, 0.0) + items[i].FmtValue.doubleValue;
    }
    return busy;
  }

 private:
  const DWORD program_;
  PDH_HQUERY query_ = nullptr;
  PDH_HCOUNTER counter_ = nullptr;
};

}  // namespace hw_share
