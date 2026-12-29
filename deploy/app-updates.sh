#!/bin/sh
# Turns updating this server from the app on or off. See "Update from the app" in
# docs/self-hosting.md.
set -eu

fail() {
    echo "Error: $1" >&2
    exit 1
}

channel=stable
case "$*" in
    on | off) ;;
    "on --test-versions") channel="test" ;;
    *)
        echo "Usage: $0 on [--test-versions]" >&2
        echo "       $0 off" >&2
        exit 2
        ;;
esac

cd "$(dirname "$0")"
NULL9_DIR=$(pwd -P)
NULL9_CHANNEL=$channel
NULL9_UPDATER=${NULL9_UPDATER:-null9-updater}
export NULL9_DIR NULL9_CHANNEL NULL9_UPDATER
helper() { docker compose --project-name "$NULL9_UPDATER" -f updater/compose.yaml "$@"; }

if [ "$1" = off ]; then
    helper down
    rm -f update/status/alive
    echo "Off. The server can only be updated on this machine now."
    exit 0
fi

if [ ! -s .env ] || [ ! -d update/request ]; then
    fail "run setup.sh first, as in the steps for updating"
fi
[ "$(uname -m)" = x86_64 ] || fail "there are no ready-made servers for this kind of processor yet"
keys=${NULL9_TEST_KEYS:-app/release-keys}
if [ "$channel" = test ]; then
    [ -s "../$keys/test.pub" ] || fail "this version has no key for test versions"
    echo "Test versions come out after every change and have faults. They are also less"
    echo "protected: their signing key is kept at GitHub. Someone who breaks into Null9's"
    echo "GitHub account could take over this whole machine when you press Update server."
    echo
else
    [ -s "../$keys/main.pub" ] ||
        fail "there is no stable version yet. For test versions: $0 on --test-versions"
fi
docker build --build-arg "KEYS=$keys" -t "$NULL9_UPDATER" -f updater/Dockerfile ..
helper up -d --force-recreate
echo "On, for $channel versions. People who run this server find the button in the app, in"
echo "the server's settings under Updates."
