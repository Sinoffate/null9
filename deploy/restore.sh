#!/bin/sh
# Replaces all accounts and messages with those in a backup file, and puts back the
# shared files. If the backup can't be read, the server keeps what it has.
set -eu

if [ $# -lt 1 ] || [ $# -gt 2 ] || [ ! -r "$1" ] || [ ! -r "${2:-$1}" ]; then
    echo "Usage: $0 <database backup> [shared files backup]" >&2
    exit 2
fi
exec < "$1"
files=${2:+$(realpath "$2")}
cd "$(dirname "$0")"
exec 9< files
flock -n 9 || { echo "Error: clear-files.sh or another restore is running." >&2; exit 1; }

in_database() {
    docker compose exec -T database "$@"
}

in_database psql -qU postgres -v ON_ERROR_STOP=1 \
    -c "DROP DATABASE IF EXISTS null9_restored" \
    -c "CREATE DATABASE null9_restored OWNER null9" < /dev/null
in_database pg_restore -U null9 -d null9_restored --exit-on-error
# A device signed out after the backup was made must not come back.
in_database psql -qU null9 -d null9_restored -v ON_ERROR_STOP=1 -c "DELETE FROM sessions" < /dev/null

# Every file has a name of its own that is never used again, so adding files can't harm
# what the server has now.
if [ -n "$files" ]; then
    tar -tf "$files" > /dev/null < /dev/null
    tar -xf "$files" -C files --no-same-owner < /dev/null
    chown -R --reference=secrets/livekit-keys.yaml files
fi

# Both names change in one step, so there is always a database called null9.
docker compose stop server < /dev/null
swapped=true
in_database psql -qU postgres -v ON_ERROR_STOP=1 \
    -c "DROP DATABASE IF EXISTS null9_replaced" \
    -c "BEGIN; ALTER DATABASE null9 RENAME TO null9_replaced; ALTER DATABASE null9_restored RENAME TO null9; COMMIT" \
    < /dev/null || swapped=false
docker compose up -d --wait server < /dev/null
if [ "$swapped" = false ]; then
    echo "Error: the backup was not restored. The server still has what it had." >&2
    exit 1
fi
in_database psql -qU postgres -c "DROP DATABASE null9_replaced" < /dev/null
echo "Restored. Everyone has to sign in again."
echo "Accounts that were deleted after this backup was made are back. Delete them again:"
echo "docker compose exec -T server /null9-server delete-account <username>"
