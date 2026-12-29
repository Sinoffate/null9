#!/bin/sh
# Starts the app for app.py, with a home folder and a key store of its own that has one sign-in.
# usage: dbus-run-session -- session.sh <folder> <app>
set -eu
export HOME="$1" XDG_DATA_HOME="$1/data" XDG_CONFIG_HOME="$1/config" XDG_CACHE_HOME="$1/cache"
printf 'speed\n' | gnome-keyring-daemon --unlock --components=secrets > /dev/null
# The app's key store plugin looks for an entry whose schema is "." today, because of a mistake in
# it. The other one is what it means to use.
for schema in . io.github.sinoffate.null9/FlutterSecureStorage; do
  secret-tool store --label=null9 xdg:schema "$schema" \
    account io.github.sinoffate.null9.secureStorage < "$1/secrets.json"
done
touch "$1/ready"
while [ ! -e "$1/go" ]; do sleep 0.02; done
exec taskset -c "$SPEED_CORES" "$2"
