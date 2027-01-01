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
    # The helper may have been in the middle of trying a version.
    COMPOSE_PROJECT_NAME=${NULL9_PROJECT:-null9} ./try-update.sh clear
    echo "Off. The server can only be updated on this machine now."
    exit 0
fi

# The folder of the server that this machine has already, if that is not this one. Someone who
# unpacked an update in the wrong folder has two.
elsewhere() {
    from=$(docker ps -a --filter "label=com.docker.compose.project=${NULL9_PROJECT:-null9}" \
        --filter label=com.docker.compose.service=server \
        --format '{{.Label "com.docker.compose.project.working_dir"}}' 2> /dev/null | head -n 1)
    if [ -z "$from" ] || [ ! -d "$from" ] || [ "$(cd "$from" && pwd -P)" = "$(pwd -P)" ]; then return 1; fi
}
if elsewhere; then
    fail "this is not your server's folder. Your server is in $from. Go there first: cd $from"
fi
if [ ! -s .env ] || [ ! -d update/request ]; then
    fail "run setup.sh first, as in the steps for updating"
fi
! grep -qs '^ROLE=copy' spare/settings || fail "this machine is a spare, so update it by hand"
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
