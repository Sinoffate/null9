#include "card.h"

#include <array>
#include <atomic>
#include <utility>

#include "shared.h"

namespace hw_watch {

namespace {

constexpr int kMostFailures = 3;

std::atomic<bool> is_card_allowed{false};

// A card can be fine with one format and fail at another. So each has its own count.
std::array<std::atomic<int>, 3> all_failures = {};

std::atomic<int>& FailuresOf(const std::wstring& mode) {
  return all_failures[mode == kH265 ? 1 : mode == kAv1 ? 2 : 0];
}

class CardStream : public Stream {
 public:
  CardStream(std::unique_ptr<Stream> stream, std::atomic<int>* failures)
      : stream_(std::move(stream)), failures_(failures) {}

  Answer Decode(const uint8_t* data, size_t size, View* view) override {
    if (!stream_) return Answer::kUnfit;
    if (!is_card_allowed) {
      // This ends the program.
      stream_.reset();
      return Answer::kUnfit;
    }
    const Answer answer = stream_->Decode(data, size, view);
    if (answer == Answer::kFailed && !std::exchange(has_failed_, true)) ++*failures_;
    return answer;
  }

  uint32_t program() const override { return stream_ ? stream_->program() : 0; }
  const std::string& failure() const override {
    static const std::string none;
    return stream_ ? stream_->failure() : none;
  }

 private:
  std::unique_ptr<Stream> stream_;
  std::atomic<int>* const failures_;
  bool has_failed_ = false;
};

}  // namespace

void AllowCard(bool is_allowed) {
  if (is_allowed && !is_card_allowed) {
    for (auto& failures : all_failures) failures = 0;
  }
  is_card_allowed = is_allowed;
}

std::unique_ptr<Stream> OpenOnCard(const std::wstring& path, const std::wstring& mode) {
  std::atomic<int>& failures = FailuresOf(mode);
  if (!is_card_allowed || failures >= kMostFailures) return nullptr;
  std::string failure;
  auto stream = StartStream(path, &failure, mode);
  if (stream) return std::make_unique<CardStream>(std::move(stream), &failures);
  ++failures;
  return nullptr;
}

}  // namespace hw_watch
