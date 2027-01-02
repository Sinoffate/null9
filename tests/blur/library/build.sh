#!/usr/bin/env bash
# Builds through.cpp with the guard and our media library, on Linux.
#
#   library/build.sh <folder of the unpacked library>
set -euo pipefail
library=$(realpath "$1")
cd "$(dirname "$0")/.."
cargo build --release --locked
c++ -std=c++17 -O2 -Wall -Werror -DRTC_DESKTOP_DEVICE -isystem "$library/include" \
  -I../../app/packages/camera_background/native \
  library/through.cpp target/release/libblur.a -L"$library/lib" -lwebrtc \
  -Wl,-rpath,"$library/lib" -lpthread -ldl -lm -o target/through
