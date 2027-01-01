#!/bin/sh
# Starts a new version on a copy of this server's database, while the real server goes on.
#
#   ./try-update.sh          by hand, once the new version is built
#   try-update.sh for-helper <image> <its compose.yaml>
#   try-update.sh clear      what is left of one that was cut short
#
# The copy has a database server of its own, no network, and none of the server's keys, and
# goes away again. Never print a message of the database or of the new version: it could hold a piece
# of what people wrote. Exits with 3 if the version does not start, with 4 without enough
# space, and with 1 if it could not be tried.
set -u
umask 077
cd "${NULL9_DIR:-$(dirname "$0")}" || exit 1

project=${COMPOSE_PROJECT_NAME:-null9}
name=$project-try
data=/var/lib/postgresql/data
mode=${1:-by-hand}
case "$mode:$#" in
    by-hand:0 | clear:1) ;;
    for-helper:3) ;;
    *)
        echo "Usage: $0" >&2
        exit 2
        ;;
esac
image=${2:-$project-server}
postgres=$(sed -n 's/^ *image: \(postgres:[^ ]*\)$/\1/p' "${3:-compose.yaml}")
# Space in megabytes that has to stay free, because the real database is on the same disk.
spare=${NULL9_TRY_SPARE_MB:-2048}

log() { echo "$(date -u +%FT%TZ) try-update: $*" >&2; }
fail() {
    log "$2"
    exit "$1"
}
clear_copy() {
    docker rm -f -v "$name-server" "$name-database" > /dev/null 2>&1
    docker volume rm "$name-data" "$name-socket" > /dev/null 2>&1
    left=$(docker volume ls -q --filter "name=^$name-")
    [ -z "$left" ] || log "could not delete the copy of the database: $left"
}
if [ "$mode" = clear ]; then
    clear_copy
    exit 0
fi

# The same for both. They give way when the real server needs the processor.
contain() {
    part=$1
    shift
    docker run -d --name "$name-$part" --network none --read-only --cap-drop ALL \
        --security-opt no-new-privileges --cpu-shares 128 --log-opt max-size=10m "$@" > /dev/null 2>&1
}
in_copy() { docker exec "$name-database" "$@" 2> /dev/null; }
copy_says() { in_copy psql -XqAt -v ON_ERROR_STOP=1 -U null9 -d null9 -c "$1"; }

real=$(docker ps -q --filter "label=com.docker.compose.project=$project" \
    --filter label=com.docker.compose.service=database | head -n 1)
[ -n "$real" ] || fail 1 "the server's database is not running"
[ -z "$(docker ps -q --filter "name=^$name-")" ] || fail 1 "another try is still running. If not: $0 clear"
clear_copy

# A change can write a table anew, so this is more than the copy itself.
size=$(docker exec "$real" psql -XqAt -U null9 -d null9 -c "SELECT pg_database_size('null9') / 1048576" 2> /dev/null)
free=$(docker exec "$real" df -Pk "$data" 2> /dev/null | awk 'NR == 2 { print int($4 / 1024) }')
if [ -z "$size" ] || [ -z "$free" ]; then fail 1 "the server's database does not answer"; fi
if [ "$free" -lt $((size * 3 + spare)) ]; then
    [ "$mode" = for-helper ] ||
        echo "There is too little space to try the new version: $free MB are free, and it takes $((size * 3 + spare))."
    fail 4 "not enough space"
fi

trap clear_copy EXIT
trap 'exit 1' HUP INT TERM
[ "$mode" = for-helper ] || echo "Trying the new version on a copy of the database. The server goes on."

# If the machine stops, the copy is thrown away, so it need not reach the disk at once.
contain database --user postgres --tmpfs /tmp -e POSTGRES_HOST_AUTH_METHOD=trust \
    -v "$name-data:$data" -v "$name-socket:/var/run/postgresql" "$postgres" \
    postgres -c listen_addresses= -c fsync=off -c wal_level=minimal -c max_wal_senders=0 \
    -c max_wal_size=256MB -c log_error_verbosity=terse -c log_min_error_statement=panic \
    -c "log_line_prefix=code %e " || fail 1 "cannot start a database for the copy"
tries=0
# The first start runs a temporary database before the real one.
until in_copy grep -qx postgres /proc/1/comm && in_copy pg_isready -q; do
    tries=$((tries + 1))
    [ "$tries" -lt 120 ] || fail 1 "the database for the copy does not start"
    sleep 1
done
in_copy psql -Xq -v ON_ERROR_STOP=1 -U postgres -c "CREATE ROLE null9 LOGIN" \
    -c "CREATE DATABASE null9 OWNER null9" || fail 1 "cannot make a database for the copy"
# In one transaction, which writes everything only once.
docker exec "$real" pg_dump -U null9 -Fc --exclude-table-data=call_groups null9 2> /dev/null |
    docker exec -i "$name-database" pg_restore -U null9 -d null9 --single-transaction 2> /dev/null ||
    fail 1 "cannot copy the database"
since=$(copy_says "SELECT clock_timestamp()") || fail 1 "cannot read the copy"

answers() { docker exec "$name-server" /null9-server healthcheck > /dev/null 2>&1; }
# As long as an update waits for the real one, which is ten minutes.
starts() {
    contain server --pull never --user "$(sed -n 's/^NULL9_USER=//p' .env | tail -n 1)" \
        -e "DATABASE_URL=postgres:///null9?host=/run/postgresql&user=null9" \
        -v "$name-socket:/run/postgresql" "$image" || return 1
    until=$(($(date +%s) + 600))
    while [ "$(date +%s)" -lt "$until" ]; do
        [ "$(docker inspect --format '{{.State.Running}}' "$name-server")" = true ] || return 1
        if answers; then
            sleep 5
            if answers; then return 0; fi
        fi
        sleep 1
    done
    return 1
}
if ! starts; then
    # Only these parts of the messages, which hold nothing from the database.
    log "$image does not start. It ended with $(docker inspect --format '{{.State.ExitCode}}' "$name-server" 2> /dev/null)"
    docker logs "$name-server" 2>&1 | grep -Eo 'while executing migration [0-9]+|migration [0-9]+ was previously applied but (is missing|has been modified)' |
        tail -n 1 >&2
    docker logs "$name-database" 2>&1 | sed -nE 's/^code ([0-9A-Z]{5}) (ERROR|FATAL):.*/PostgreSQL error \1/p' | tail -n 3 >&2
    [ "$mode" = for-helper ] || {
        echo "The new version does not start on this server's data, so don't start it. The server"
        echo "still runs the old one."
    }
    exit 3
fi

took=$(copy_says "SELECT ceil(coalesce(sum(execution_time), 0) / 1e9)::bigint FROM _sqlx_migrations
    WHERE installed_on >= '$since' AND execution_time > 0")
case $took in '' | *[!0-9]*) took=0 ;; esac
log "$image starts. Changing the copy of the database took $took second(s)"
if [ "$mode" = for-helper ]; then
    echo "$took"
else
    echo "It starts. The change of the database took $took second(s)."
fi
