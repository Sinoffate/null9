#!/bin/sh
# Installs or removes the trial. Run it as root, and give it the name of the person whose
# games get the gamepad:
#   sudo system/install.sh target/release/gamepad-trial "$USER"
#   sudo system/install.sh --remove
set -eu
here=$(dirname "$0")
units=/etc/systemd/system
folder=/usr/local/lib/null9-gamepad-trial

if [ "${1-}" = --remove ]; then
  systemctl disable --now null9-gamepad-trial.socket || true
  systemctl stop 'null9-gamepad-trial@*.service' || true
  rm -f "$units/null9-gamepad-trial.socket" "$units/null9-gamepad-trial@.service"
  rm -rf "$folder"
  systemctl daemon-reload
  exit
fi

program=$1
person=$(id -un -- "$2")
version=$(systemctl --version | sed -n '1s/^systemd \([0-9]*\).*/\1/p')
if [ "$version" -lt 253 ]; then
  echo "This needs systemd 253 or newer, and here is $version." >&2
  exit 1
fi
install -D -m 0755 "$program" "$folder/gamepad-trial"
sed "s/@PERSON@/$person/" "$here/null9-gamepad-trial.socket" > "$units/null9-gamepad-trial.socket"
install -m 0644 "$here/null9-gamepad-trial@.service" "$units/"
chmod 0644 "$units/null9-gamepad-trial.socket"
systemctl daemon-reload
systemctl enable null9-gamepad-trial.socket
systemctl restart null9-gamepad-trial.socket
