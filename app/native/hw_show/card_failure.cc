#include "card_failure.h"

#include <mutex>

namespace hw_show {

namespace {

std::mutex mutex;
Failures reported;

}  // namespace

void Report(const Failure& failure) noexcept {
  const std::lock_guard<std::mutex> lock(mutex);
  if (reported.count < INT32_MAX) ++reported.count;
  reported.last = failure;
}

Failures Reported() noexcept {
  const std::lock_guard<std::mutex> lock(mutex);
  return reported;
}

}  // namespace hw_show
