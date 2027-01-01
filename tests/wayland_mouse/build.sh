#!/bin/sh
# Builds the three small programs into the folder that is given.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
out=$1
protocols=$(pkg-config --variable=pkgdatadir wayland-protocols)
make() {
  wayland-scanner client-header "$2" "$out/$1.h"
  wayland-scanner private-code "$2" "$out/$1.c"
}
make xdg-shell "$protocols/stable/xdg-shell/xdg-shell.xml"
make pointer-constraints \
  "$protocols/unstable/pointer-constraints/pointer-constraints-unstable-v1.xml"
make fake-input /usr/share/plasma-wayland-protocols/fake-input.xml
# The headers of PipeWire need parts of C that -Wpedantic complains about.
flags="-std=gnu11 -O2 -Wall -Wextra -Werror -I$out"
# shellcheck disable=SC2046,SC2086
{
  cc $flags -Wno-missing-field-initializers -Wno-unused-parameter "$here/probe.c" -o "$out/probe" $(pkg-config --cflags --libs libpipewire-0.3)
  cc $flags "$here/window.c" "$out/xdg-shell.c" "$out/pointer-constraints.c" \
    -o "$out/window" $(pkg-config --cflags --libs wayland-client wayland-cursor)
  cc $flags "$here/kde_hand.c" "$out/fake-input.c" -o "$out/kde_hand" \
    $(pkg-config --cflags --libs wayland-client)
}
