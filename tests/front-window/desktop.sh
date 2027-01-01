#!/bin/sh
# Runs trial.py in a real desktop without a monitor, in a container that is thrown away.
#
#   desktop.sh gnome|kde|gnome-x11|kde-x11 [checks for trial.py]
#
# The container gets every right on this computer (--privileged), because systemd runs in it.
set -eu
cd "$(dirname "$0")"
desktop=$1
shift
case $desktop in *-x11) base=ubuntu:24.04 ;; *) base=ubuntu:26.04 ;; esac
image=null9-front-window-$desktop
docker build -q ${BUILD:-} --build-arg BASE="${BASE:-$base}" --build-arg DESKTOP="$desktop" -t "$image" . >&2
box=$(docker run -d -t --rm --privileged --cgroupns=private --tmpfs /run --tmpfs /tmp:exec \
  "$image" ${INIT:-})
trap 'docker kill "$box" >/dev/null' EXIT

# Runs a command in the session of the person at the computer.
as_player() {
  docker exec "$box" setpriv --reuid=1000 --regid=1000 --init-groups env HOME=/home/player \
    USER=player XDG_RUNTIME_DIR=/run/user/1000 LANG=C.UTF-8 LIBGL_ALWAYS_SOFTWARE=1 \
    DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus NO_AT_BRIDGE=1 DISPLAY=:0 "$@"
}

# Starts the desktop, as a real session of systemd-logind, so that it can be locked.
session() {
  type=$1 name=$2
  shift 2
  docker exec "$box" systemd-run -q --unit=desktop --uid=1000 -p PAMName=login \
    -p StandardOutput=file:/tmp/desktop.log -p StandardError=file:/tmp/desktop.log \
    -E HOME=/home/player -E XDG_RUNTIME_DIR=/run/user/1000 -E LANG=C.UTF-8 \
    -E DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus -E LIBGL_ALWAYS_SOFTWARE=1 \
    -E XDG_SESSION_TYPE="$type" -E XDG_SESSION_CLASS=user -E XDG_CURRENT_DESKTOP="$name" \
    -E QT_QUICK_BACKEND=software "$@"
}

for _ in $(seq 60); do
  docker exec "$box" test -S /run/user/1000/bus && break
  sleep 0.5
done
case $desktop in
  gnome*) docker exec "$box" systemctl start gdm ;;  # GNOME only locks when this runs.
esac
case $desktop in
  *-x11)
    docker exec "$box" systemd-run -q --unit=x --uid=1000 Xvfb :0 -screen 0 1280x720x24
    sleep 2
    ;;
esac
case $desktop in
  gnome) session wayland GNOME gnome-shell --headless --unsafe-mode --virtual-monitor 1280x720 ;;
  gnome-x11) session x11 GNOME -E DISPLAY=:0 gnome-shell --x11 --unsafe-mode ;;
  kde) session wayland KDE -E KDE_FULL_SESSION=true -E KDE_SESSION_VERSION=6 \
    kwin_wayland --virtual --width 1280 --height 720 --xwayland ;;
  kde-x11) session x11 KDE -E KDE_FULL_SESSION=true -E KDE_SESSION_VERSION=5 -E DISPLAY=:0 \
    sh -c 'kactivitymanagerd & kglobalaccel5 & ksmserver & exec kwin_x11' ;;
esac
sleep 10
if [ "$desktop" = kde ]; then
  docker exec -d "$box" setpriv --reuid=1000 --regid=1000 --init-groups env HOME=/home/player \
    XDG_RUNTIME_DIR=/run/user/1000 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus \
    WAYLAND_DISPLAY=wayland-0 QT_QUICK_BACKEND=software XDG_CURRENT_DESKTOP=KDE \
    KDE_FULL_SESSION=true KDE_SESSION_VERSION=6 XDG_MENU_PREFIX=plasma- plasmashell
  sleep 5
fi
case $desktop in
  gnome) set -- XAUTHORITY="$(docker exec "$box" sh -c 'ls /run/user/1000/.mutter-Xwayland*')" \
    WAYLAND_DISPLAY=wayland-0 python3 /trial/trial.py "$@" ;;
  kde) set -- WAYLAND_DISPLAY=wayland-0 python3 /trial/trial.py "$@" ;;
  *) set -- python3 /trial/trial.py "$@" ;;
esac
as_player "$@" 2>&1 || { docker exec "$box" tail -20 /tmp/desktop.log; exit 1; }
