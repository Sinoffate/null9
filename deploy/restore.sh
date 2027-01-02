#!/bin/sh
# Replaces all accounts and messages with those in a backup, and puts back the shared
# files. If the backup can't be read, the server keeps what it has.
set -eu

if [ $# -lt 1 ] || [ $# -gt 2 ] || [ ! -r "$1" ] || [ ! -r "${2:-$1}" ] || { [ -d "$1" ] && [ $# -gt 1 ]; }; then
    echo "Usage: $0 <database backup> [shared files backup]" >&2
    echo "       $0 <folder of a nightly backup, such as nightly/backups/2027-01-31T020000Z>" >&2
    exit 2
fi
nightly=
if [ -d "$1" ]; then
    nightly=$(realpath "$1")
    if ! (cd "$nightly" && sha256sum -c sums > /dev/null 2>&1); then
        echo "Error: this backup is damaged or not complete. Take another one." >&2
        exit 1
    fi
    # The names become paths here, and a network drive may let others write to it.
    if grep -Evq '^[0-9a-f]{64}  ([0-9a-f]{2}|kept)/[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$' "$nightly/files"; then
        echo "Error: the list of shared files in this backup is not one that Null9 made." >&2
        exit 1
    fi
    exec < "$nightly/database"
else
    exec < "$1"
fi
files=${2:+$(realpath "$2")}
cd "$(dirname "$0")"
exec 9< files
flock -n 9 || { echo "Error: clear-files.sh, a backup or another restore is running. Try again in a few minutes." >&2; exit 1; }

in_database() {
    docker compose exec -T database "$@"
}

in_database psql -qU postgres -v ON_ERROR_STOP=1 \
    -c "DROP DATABASE IF EXISTS null9_restored" \
    -c "CREATE DATABASE null9_restored OWNER null9" < /dev/null
in_database pg_restore -U null9 -d null9_restored --exit-on-error
# A device signed out after the backup was made must not come back. And nobody gets a server
# because of days that were counted in another time: see docs/stepping-in.md. A backup from
# before that has no such function.
in_database psql -qU null9 -d null9_restored -v ON_ERROR_STOP=1 <<'EOF'
BEGIN;
DELETE FROM sessions;
DO $$ BEGIN
    IF to_regprocedure('public.stand_ins_start_anew()') IS NOT NULL THEN
        PERFORM public.stand_ins_start_anew();
    END IF;
END $$;
COMMIT;
EOF

# Every file has a name of its own that is never used again, so adding files can't harm
# what the server has now.
if [ -n "$files" ]; then
    tar -tf "$files" > /dev/null < /dev/null
    tar -xf "$files" -C files --no-same-owner < /dev/null
    chown -R --reference=secrets/livekit-keys.yaml files
elif [ -n "$nightly" ]; then
    bad=0
    while read -r sum path; do
        # What the server still has is the same file.
        [ ! -e "files/$path" ] || continue
        mkdir -p "files/${path%/*}"
        if cp "$nightly/../../files/$path" "files/$path" 2> /dev/null &&
            [ "$(sha256sum < "files/$path")" = "$sum  -" ]; then continue; fi
        rm -f "files/$path"
        bad=$((bad + 1))
    done < "$nightly/files"
    chown -R --reference=secrets/livekit-keys.yaml files
    [ "$bad" = 0 ] || echo "Warning: $bad shared file(s) were missing or damaged in the backup." >&2
fi

# Both names change in one step, so there is always a database called null9.
docker compose stop server < /dev/null
# On a slow disk, Docker's list can still say "running" for a moment, and "up" below goes by that.
for _ in $(seq 60); do
    [ -n "$(docker compose ps -q --status running server < /dev/null)" ] || break
    sleep 1
done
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
