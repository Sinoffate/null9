#!/bin/bash
# Builds Leptonica, Tesseract and our small reader from their sources, with nothing that reads
# files or the network. Usage: build-tesseract.sh <work folder> [more options for CMake]
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$1" && work=$(cd "$1" && pwd)
shift
fetch() { # name, tag, commit
  [ -d "$work/$1" ] || git -c advice.detachedHead=false clone --quiet --depth 1 --branch "$2" "https://github.com/$4/$1" "$work/$1"
  test "$(git -C "$work/$1" rev-parse HEAD)" = "$3"
}
fetch leptonica 1.87.0 13275a278eb55b5746e33f95fbf5a2c8f604b3ab DanBloomberg
fetch tesseract 5.5.6 fd17c671c51d6f752f5497345b8cd789297042a6 tesseract-ocr
common=(-DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF "-DCMAKE_INSTALL_PREFIX=$work/done"
  "-DCMAKE_PREFIX_PATH=$work/done" "-DCMAKE_MODULE_PATH=$here/android-parts" "-DCMAKE_FIND_ROOT_PATH=$work/done" -DCMAKE_POLICY_DEFAULT_CMP0091=NEW
  '-DCMAKE_MSVC_RUNTIME_LIBRARY=MultiThreaded' "$@")
cmake -S "$work/leptonica" -B "$work/build-leptonica" "${common[@]}" -DSW_BUILD=OFF -DENABLE_ZLIB=OFF -DENABLE_PNG=OFF \
  -DENABLE_GIF=OFF -DENABLE_JPEG=OFF -DENABLE_TIFF=OFF -DENABLE_WEBP=OFF -DENABLE_OPENJPEG=OFF
cmake --build "$work/build-leptonica" --target install --config Release --parallel 4
cmake -S "$work/tesseract" -B "$work/build-tesseract" "${common[@]}" -DSW_BUILD=OFF -DBUILD_TRAINING_TOOLS=OFF -DGRAPHICS_DISABLED=ON \
  -DDISABLED_LEGACY_ENGINE=ON -DDISABLE_TIFF=ON -DDISABLE_ARCHIVE=ON -DDISABLE_CURL=ON -DOPENMP_BUILD=OFF -DENABLE_NATIVE=OFF \
  -DENABLE_CCACHE=OFF -DINSTALL_CONFIGS=OFF -DUSE_SYSTEM_ICU=OFF \
  -DLEPT_TIFF_RESULT=1 -DLEPT_TIFF_RESULT__TRYRUN_OUTPUT=
cmake --build "$work/build-tesseract" --target install --config Release --parallel 4
cmake -S "$here/reader-tesseract" -B "$work/build-reader" "${common[@]}"
cmake --build "$work/build-reader" --config Release --parallel 4
