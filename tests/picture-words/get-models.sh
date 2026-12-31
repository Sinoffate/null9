#!/bin/bash
# Gets the models both readers need, and checks that they are the ones we tried.
# Usage: get-models.sh <folder>
set -euo pipefail
mkdir -p "$1" && cd "$1"
data=https://raw.githubusercontent.com/tesseract-ocr/tessdata_fast/88169441a5a6de8aa40939d709b3db1ab4270774
curl -fsSL -o eng.traineddata "$data/eng.traineddata"
# ocrs names the place of its models only in its program for the command line.
curl -fsSL https://raw.githubusercontent.com/robertknight/ocrs/ocrs-v0.14.0/ocrs-cli/src/main.rs |
  grep -oE 'https://[^"]+/text-(detection|recognition)\.onnx' | sort -u |
  while read -r place; do curl -fsSL -o "$(basename "$place")" "$place"; done
sha256sum --check <<'SUMS'
7d4322bd2a7749724879683fc3912cb542f19906c83bcc1a52132556427170b2  eng.traineddata
a917b23dbd9524b465df7e922641b3ff2981623df4ded5a0234004ef2fee7cfe  text-detection.onnx
86c145c2edb96c8caed5b1ebb8f44d706408922211451c309c625157dd6061c5  text-recognition.onnx
SUMS
