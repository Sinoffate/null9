#!/bin/sh
# Turns the nightly backups on or off, and tells how they are doing. See "Back up every night"
# in docs/self-hosting.md.
set -eu

fail() {
    echo "Error: $1" >&2
    exit 1
}
usage() {
    echo "Usage: $0 on [--copy-to <folder on another disk> | --no-copy]" >&2
    echo "       $0 off | now | test | status" >&2
    exit 2
}

second=
case "${1:-} ${2:-}:$#" in
    "on :1" | "on --no-copy:2" | "off :1" | "now :1" | "test :1" | "status :1") ;;
    "on --copy-to:3")
        case $3 in
            /*) ;;
            *) fail "give the whole path of the second folder, starting with /" ;;
        esac
        # It goes into a file that Docker Compose reads.
        case $3 in *["'
\\"]*) fail "the path of the second folder has a character that does not work here" ;; esac
        [ -d "$3" ] || fail "there is no folder $3"
        second=$(realpath "$3")/null9-backups
        ;;
    *) usage ;;
esac
cd "$(dirname "$0")"
if grep -q '^COMPOSE_FILE=.*compose\.spare-copy' .env 2> /dev/null; then
    fail "this machine is a spare. Turn the backups on where the main server runs"
fi
if [ ! -s .env ] || [ ! -d nightly ]; then fail "run setup.sh first, as in the steps for updating"; fi

# Removes a setting from .env, and adds it again with a value.
set_line() {
    grep -v "^$1=" .env > .env.new || true
    [ -z "${2:-}" ] || echo "$1='$2'" >> .env.new
    cat .env.new > .env
    rm .env.new
}
is_on() { grep -q '^COMPOSE_PROFILES=.*backups' .env; }

case $1 in
    now | test | status)
        is_on || fail "backups are off. Turn them on: $0 on"
        exec docker compose exec -T backup sh /backup.sh "$1"
        ;;
    off)
        docker compose --profile backups rm -s -f backup backup-check
        # Only the database of a test could be in there, if one was going on.
        docker volume rm "${COMPOSE_PROJECT_NAME:-null9}_backup-test" > /dev/null 2>&1 || true
        set_line COMPOSE_PROFILES
        # Tells the Null9 server that no backups are to be expected.
        rm -f nightly/status/on
        echo "Off. The backups that you have stay in deploy/nightly."
        exit 0
        ;;
esac

umask 077
owner=$(sed -n 's/^NULL9_USER=//p' .env)
if [ -n "$second" ]; then
    case $second/ in "$(pwd -P)"/*) fail "the second folder can't be inside this one" ;; esac
    mkdir -p "$second" || fail "can't write to $3"
    [ "$(id -u)" -ne 0 ] || chown "$owner" "$second" 2> /dev/null || true
    chmod 700 "$second" 2> /dev/null || true
    if [ "$(stat -c '%a %u' "$second")" != "700 ${owner%:*}" ]; then
        rmdir "$second" 2> /dev/null || true
        echo "Error: other people on this machine could read the backups in $3." >&2
        echo "That disk or network drive does not keep who may read a file. Connect it with the" >&2
        echo "options uid=${owner%:*},gid=${owner#*:},umask=077 or, for a Windows share," >&2
        echo "uid=${owner%:*},gid=${owner#*:},file_mode=0600,dir_mode=0700." >&2
        exit 1
    fi
    # Tells the disk from the empty folder that is there without it.
    echo "Backups of a Null9 server. Without this file, no more are written here." > "$second/null9-backups"
    [ "$(id -u)" -ne 0 ] || chown "$owner" "$second/null9-backups" 2> /dev/null || true
    [ "$(stat -c %d "$second")" != "$(stat -c %d nightly)" ] ||
        echo "Warning: $3 looks like it is on the same disk as the server. Then both can be lost together."
    set_line NULL9_BACKUP_COPY "$second"
elif [ "${2:-}" = --no-copy ]; then
    set_line NULL9_BACKUP_COPY
fi
if [ -e /etc/localtime ]; then
    cat /etc/localtime > nightly/localtime
    [ "$(id -u)" -ne 0 ] || chown "$owner" nightly/localtime
fi
set_line COMPOSE_PROFILES backups
docker compose up -d --no-build --no-deps --force-recreate backup backup-check
echo "On. The first backup and its test start now, and then there is one each night. See how"
echo "they are doing: $0 status"
grep -q '^NULL9_BACKUP_COPY=' .env ||
    echo "A backup on the same disk is lost with that disk. For a second one: $0 on --copy-to <folder>"
