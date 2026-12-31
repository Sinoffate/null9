#!/system/bin/sh
# Runs in the emulator. Usage: android.sh (in the folder with the files)
cd /data/local/tmp/trial || exit 1
chmod +x reader-*
./reader-tesseract --page 11 --scale 2 --flip --ticks models grey/*.pgm > tesseract.out
./reader-ocrs --tiles --ticks models grey/*.pgm > ocrs.out
RAYON_NUM_THREADS=2 RTEN_NUM_THREADS=2 ./reader-ocrs --tiles --ticks models grey/*.pgm > ocrs2.out
