// The part of a picture that goes out, for whoever enlarges it.
#pragma once

namespace hw_share {

// From 0 to 1. It has the shape of the whole picture.
struct Part {
  float left = 0;
  float top = 0;
  float size = 1;

  bool operator==(const Part& other) const {
    return left == other.left && top == other.top && size == other.size;
  }
};

}  // namespace hw_share
