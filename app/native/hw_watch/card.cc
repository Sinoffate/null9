#include "card.h"

#include <atomic>
#include <utility>

namespace hw_watch {

namespace {

constexpr int kMostFailures = 3;

std::atomic<bool> is_card_allowed{false};
std::atomic<int> failures{0};

class CardStream : public Stream {
 public:
  explicit CardStream(std::unique_ptr<Stream> stream) : stream_(std::move(stream)) {}

  Answer Decode(const uint8_t* data, size_t size, View* view) override {
    if (!stream_) return Answer::kUnfit;
    if (!is_card_allowed) {
      // This ends the program.
      stream_.reset();
      return Answer::kUnfit;
    }
    const Answer answer = stream_->Decode(data, size, view);
    if (answer == Answer::kFailed && !std::exchange(has_failed_, true)) ++failures;
    return answer;
  }

  uint32_t program() const override { return stream_ ? stream_->program() : 0; }
  const std::string& failure() const override {
    static const std::string none;
    return stream_ ? stream_->failure() : none;
  }

 private:
  std::unique_ptr<Stream> stream_;
  bool has_failed_ = false;
};

}  // namespace

void AllowCard(bool is_allowed) {
  if (is_allowed && !is_card_allowed) failures = 0;
  is_card_allowed = is_allowed;
}

std::unique_ptr<Stream> OpenOnCard(const std::wstring& path, const std::wstring& mode) {
  if (!is_card_allowed || failures >= kMostFailures) return nullptr;
  std::string failure;
  auto stream = StartStream(path, &failure, mode);
  if (stream) return std::make_unique<CardStream>(std::move(stream));
  ++failures;
  return nullptr;
}

}  // namespace hw_watch
