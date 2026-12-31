#!/bin/bash
# Measures both readers with the settings chosen on the other set of pictures (seed 1).
# Usage: measure.sh <pictures> <reader-ocrs> <reader-tesseract> <models>
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
pictures=$1 ocrs=$2 tesseract=$3 models=$4
python=$(command -v python3 || command -v python)
show() { echo "== $1"; "$python" "$here/compare.py" score "$pictures" "$2"; grep '"ticks"' "$2"; }
"$tesseract" --page 11 --scale 2 --flip --ticks "$models" "$pictures"/grey/*.pgm > tesseract.out
show "Tesseract, one thread" tesseract.out
"$ocrs" --tiles --ticks "$models" "$pictures"/grey/*.pgm > ocrs.out
show "ocrs, all threads" ocrs.out
RAYON_NUM_THREADS=2 RTEN_NUM_THREADS=2 "$ocrs" --tiles --ticks "$models" "$pictures"/grey/*.pgm > ocrs2.out
show "ocrs, two threads" ocrs2.out
