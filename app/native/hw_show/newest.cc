#include "newest.h"

#include <utility>

namespace hw_show {

Newest::Newest(std::shared_ptr<Card> card) : picture_(std::move(card)) {}

void Newest::Put(Drawing drawing) {
  {
    const std::lock_guard<std::mutex> lock(mutex_);
    if (!was_taken_) {
      waiting_ = std::move(drawing);
      return;
    }
    is_drawing_ = true;
    waiting_ = nullptr;
  }
  const auto drawn = drawing(picture_, Thread::kOwn);
  const std::lock_guard<std::mutex> lock(mutex_);
  is_drawing_ = false;
  // Not left for Take(), because Flutter would have to wait for a card that doesn't answer. The
  // next picture is drawn here again.
  if (!drawn) return;
  // Only now, because Flutter may have taken the one before in the meantime. Nothing is drawn
  // over what it took last until it takes another one.
  was_taken_ = false;
  shown_ = *drawn;
}

Shown Newest::Take() {
  const std::lock_guard<std::mutex> lock(mutex_);
  was_taken_ = true;
  // While Put() draws, the picture before is the newest that is whole. Flutter asks again
  // after that.
  if (waiting_ && !is_drawing_) {
    if (const auto drawn = waiting_(picture_, Thread::kFlutter)) shown_ = *drawn;
    waiting_ = nullptr;
  }
  return shown_;
}

}  // namespace hw_show
