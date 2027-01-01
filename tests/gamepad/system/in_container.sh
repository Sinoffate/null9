#!/bin/sh
# Runs a script in a container that can use the trial and its gamepad:
#   system/in_container.sh archlinux:base script.sh
set -eu
exec docker run --rm --network host \
  -v "$(cd "$(dirname "$0")/.." && pwd):/trial:ro" -v "$2:/script.sh:ro" \
  -v /run/null9-gamepad-trial.sock:/run/null9-gamepad-trial.sock \
  -v /dev/input:/dev/input -v /run/udev:/run/udev:ro --device-cgroup-rule "c 13:* rw" \
  "$1" sh /script.sh
