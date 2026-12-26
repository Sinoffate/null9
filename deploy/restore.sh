#!/bin/sh
# Replaces all accounts and messages with those in a backup file. If the backup
# can't be read, the server keeps what it has.
set -eu

if [ $# -ne 1 ] || [ ! -r "$1" ]; then
    echo "Usage: $0 <backup file>" >&2
    exit 2
fi
exec < "$1"
cd "$(dirname "$0")"

in_database() {
    docker compose exec -T database "$@"
}

in_database psql -qU postgres -v ON_ERROR_STOP=1 \
    -c "DROP DATABASE IF EXISTS null9_restored" \
    -c "CREATE DATABASE null9_restored OWNER null9" < /dev/null
in_database pg_restore -U null9 -d null9_restored --exit-on-error
# A device signed out after the backup was made must not come back.
in_database psql -qU null9 -d null9_restored -v ON_ERROR_STOP=1 -c "DELETE FROM sessions" < /dev/null

docker compose stop server < /dev/null
in_database psql -qU postgres -v ON_ERROR_STOP=1 \
    -c "DROP DATABASE null9 WITH (FORCE)" \
    -c "ALTER DATABASE null9_restored RENAME TO null9" < /dev/null
docker compose up -d --wait server < /dev/null
echo "Restored. Everyone has to sign in again."
