#!/bin/sh
# Runs the trial with one desktop in the image from `docker build -t trial .`:
#   in_container.sh gnome|kde|sway [what trial.py takes]
set -eu
# KWin asks the kernel for more than a container usually gets, and for a graphics device.
devices=
if [ "$1" = kde ] && [ -e /dev/dri ]; then devices="--device /dev/dri"; fi
# shellcheck disable=SC2086
exec docker run --rm --shm-size 1g --cap-add SYS_NICE --cap-add SYS_PTRACE $devices \
  "${IMAGE:-trial}" /trial/desktop.sh "$@"
