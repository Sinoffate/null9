#!/bin/bash
# Starts a desktop without a screen in the container, and runs the trial in it:
#   desktop.sh gnome|kde|sway [what trial.py takes]
set -eu
desktop=$1
shift
if [ "$(id -u)" = 0 ]; then
  mkdir -p /run/dbus /tmp/.X11-unix
  chmod 1777 /tmp/.X11-unix
  install -d -o trial -m 700 /tmp/run
  dbus-daemon --system --fork
  # GNOME asks who is signed in, and nobody is.
  python3 -m dbusmock --system --template logind > /tmp/logind.log 2>&1 &
  sleep 2
  # Who may use the graphics device differs from system to system. KWin draws a made-up one with
  # the processor, and opens its card for that.
  for device in /dev/dri/card* /dev/dri/render*; do
    if [ -e "$device" ]; then chmod 666 "$device"; fi
  done
  exec setpriv --reuid trial --regid trial --init-groups env HOME=/home/trial \
    XDG_RUNTIME_DIR=/tmp/run LANG=C.UTF-8 \
    dbus-run-session -- "$0" "$desktop" "$@"
fi

cd
mkdir -p .config
export XDG_SESSION_TYPE=wayland LIBGL_ALWAYS_SOFTWARE=1 QT_QUICK_BACKEND=software GTK_A11Y=none
pipewire > pipewire.log 2>&1 &
sleep 0.5
wireplumber > wireplumber.log 2>&1 &
sleep 1
case $desktop in
gnome)
  export XDG_CURRENT_DESKTOP=GNOME WAYLAND_DISPLAY=wayland-0
  gsettings set org.gnome.desktop.interface enable-animations false
  gsettings set org.gnome.desktop.interface enable-hot-corners false
  gsettings set org.gnome.desktop.session idle-delay 0
  gsettings set org.gnome.mutter center-new-windows true
  gsettings set org.gnome.shell welcome-dialog-last-shown-version 99
  # Only so that the overview can be closed below.
  gnome-shell --headless --unsafe-mode --virtual-monitor 1920x1080 > desktop.log 2>&1 &
  ;;
kde)
  # The trial moves the mouse with a protocol that KWin keeps for its own programs.
  export XDG_CURRENT_DESKTOP=KDE WAYLAND_DISPLAY=wayland-0 KWIN_WAYLAND_NO_PERMISSION_CHECKS=1
  # Plasma 6 takes the many moves for a shaken mouse. It then draws a large one, and the share
  # has none.
  printf '[Plugins]\nshakecursorEnabled=false\n' > .config/kwinrc
  kwin_wayland --virtual --width 1920 --height 1080 --socket wayland-0 --no-lockscreen \
    > desktop.log 2>&1 &
  ;;
sway)
  export XDG_CURRENT_DESKTOP=sway WAYLAND_DISPLAY=wayland-1
  mkdir -p .config/xdg-desktop-portal-wlr
  printf '[screencast]\nchooser_type=none\noutput_name=HEADLESS-1\n' \
    > .config/xdg-desktop-portal-wlr/config
  echo 'output HEADLESS-1 resolution 1920x1080' > sway.conf
  WLR_BACKENDS=headless WLR_LIBINPUT_NO_DEVICES=1 WLR_RENDERER=pixman sway -c sway.conf \
    > desktop.log 2>&1 &
  ;;
esac
for _ in $(seq 60); do
  [ -S "$XDG_RUNTIME_DIR/$WAYLAND_DISPLAY" ] && break
  sleep 0.5
done
sleep 4
if [ "$desktop" = gnome ]; then
  gdbus call --session -d org.gnome.Shell -o /org/gnome/Shell -m org.gnome.Shell.Eval \
    "Main.overview.hide()" > /dev/null
fi

# The desktop may have started the portal before it was ready itself.
pkill -f '^/usr/libexec/xdg-desktop-portal$' || true
dbus-update-activation-environment --all > /dev/null
part=${desktop/sway/wlr}
"$(find /usr/libexec /usr/lib -name "xdg-desktop-portal-$part" | head -n 1)" > part.log 2>&1 &
sleep 2
/usr/libexec/xdg-desktop-portal --replace > portal.log 2>&1 &
sleep 2
dpkg-query -W gnome-shell kwin-wayland sway "xdg-desktop-portal-$part" xdg-desktop-portal \
  | grep -E "$part|$desktop|portal"
python3 /trial/trial.py /programs "$@" || {
  tail -n 15 desktop.log part.log portal.log
  exit 1
}
