// The newest picture of a track, drawn only as often as someone looks.
#pragma once

#include <functional>
#include <memory>
#include <mutex>

#include "picture.h"

namespace hw_show {

class Newest {
 public:
  // Draws one picture, and keeps its memory until then.
  using Drawing = std::function<std::optional<Shown>(Picture&, Thread)>;

  explicit Newest(std::shared_ptr<Card> card);

  // A new picture, on WebRTC's thread for this track. Draws it here, so that Flutter does not
  // have to wait for the card. If Flutter has not taken the one before, nobody may be looking,
  // and the picture only waits. One that the card refuses is left out. Call it from one thread at a
  // time.
  void Put(Drawing drawing);

  // What to show now, on Flutter's thread. Draws the picture that waits, if there is one,
  // but only if the card does that quickly.
  Shown Take();

 private:
  // Only whoever draws uses this. That is Put() while is_drawing_, and else who has the lock.
  Picture picture_;
  std::mutex mutex_;
  Drawing waiting_;
  Shown shown_;
  bool was_taken_ = true;
  bool is_drawing_ = false;
};

}  // namespace hw_show
