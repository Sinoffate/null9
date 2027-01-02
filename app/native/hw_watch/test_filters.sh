#!/usr/bin/env bash
# Tests the filters on Linux, also with random streams. Needs clang, ffmpeg and
# python3.
#
# app/native/hw_watch/test_filters.sh [seconds for the random streams]
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
seconds=${1:-40}
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
mkdir "$out/safe" "$out/values" "$out/found_264" "$out/found_265" "$out/found_av1"

flags=(-std=c++17 -g -O1 -Wall -Wextra -Werror -fno-sanitize-recover=all)
clang++ "${flags[@]}" -fsanitize=address,undefined \
  "$here/h265_filter_test.cc" "$here/h265_filter.cc" -o "$out/test" &
builds=($!)
clang++ "${flags[@]}" -fsanitize=fuzzer,address,undefined \
  "$here/fuzz.cc" "$here/h264_filter.cc" -o "$out/fuzz_264" &
builds+=($!)
clang++ "${flags[@]}" -fsanitize=fuzzer,address,undefined \
  "$here/fuzz_h265.cc" "$here/h265_filter.cc" -o "$out/fuzz_265" &
builds+=($!)
clang++ "${flags[@]}" -fsanitize=address,undefined \
  "$here/av1_filter_test.cc" "$here/av1_filter.cc" -o "$out/test_av1" &
builds+=($!)
clang++ "${flags[@]}" -fsanitize=fuzzer,address,undefined \
  "$here/fuzz_av1.cc" "$here/av1_filter.cc" -o "$out/fuzz_av1" &
builds+=($!)
for build in "${builds[@]}"; do wait "$build"; done

"$out/test" "$here/streams" "$out/safe"
"$out/test_av1" "$here/streams" "$out/values"
python3 -I "$here/compare_av1.py" "$here/streams/av1_fine" "$out/values"

# What the filter wrote has to give the same pictures. It leaves the cutting to us.
pictures() { ffmpeg -loglevel error -i "$1" "${@:2}" -f md5 -; }
for stream in "$here"/streams/fine/*.h265; do
  size=$(ffprobe -loglevel error -select_streams v -show_entries stream=width,height \
    -of csv=p=0 "$stream" | head -n 1)
  before=$(pictures "$stream")
  after=$(pictures "$out/safe/$(basename "$stream")" -vf "crop=${size/,/:}:0:0")
  if [ "$before" != "$after" ]; then
    echo "WRONG: $(basename "$stream") looks different after the filter"
    exit 1
  fi
done
echo "The pictures stay the same"

"$out/fuzz_264" -max_total_time="$seconds" -max_len=16000 -artifact_prefix="$out/" \
  "$out/found_264" "$here/../../share_part/tests" >"$out/264.log" 2>&1 &
tries=($!)
"$out/fuzz_265" -max_total_time="$seconds" -max_len=16000 -artifact_prefix="$out/" \
  "$out/found_265" "$here/streams/fine" "$here/streams/refused" >"$out/265.log" 2>&1 &
tries+=($!)
"$out/fuzz_av1" -max_total_time="$seconds" -max_len=16000 -artifact_prefix="$out/" \
  "$out/found_av1" "$here/streams/av1_fine" "$here/streams/av1_refused" >"$out/av1.log" 2>&1 &
tries+=($!)
failed=0
for try in "${tries[@]}"; do wait "$try" || failed=1; done
tail -n 1 "$out/264.log" "$out/265.log" "$out/av1.log"
if [ "$failed" != 0 ]; then
  # The input that did it, so that it can be tried again.
  tail -n 40 "$out/264.log" "$out/265.log" "$out/av1.log"
  for input in "$out"/crash-* "$out"/oom-* "$out"/timeout-*; do
    if [ -f "$input" ]; then base64 "$input"; fi
  done
  exit 1
fi
