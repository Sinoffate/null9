#!/bin/sh
# Deletes shared files that the database doesn't know about, as a restored backup can
# leave behind. It shows how many there are and asks first.
set -eu
cd "$(dirname "$0")"

# restore.sh and backup.sh lock this too. The first puts files on the disk before the database knows them.
exec 9< files
flock -n 9 || { echo "Error: restore.sh, a backup or this script is running. Try again in a few minutes." >&2; exit 1; }

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' INT TERM

# The files on disk are listed first, because the database knows about every file before
# it is uploaded. So one that is shared at this moment is never mistaken for a leftover.
# It learns of a GIF for a whole server in the same moment as the file is in place.
# A file counts only in its own folder, named after its last two characters, or in files/kept,
# where those go that only a report still holds. Anything else, such as uploads in progress in
# files/partial, is left alone.
find files -mindepth 2 -maxdepth 2 -type f > "$work/found"
sed -nE -e 's|^files/(..)/([0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{10}\1)$|\2|p' \
    -e 's|^files/kept/([0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12})$|\1|p' "$work/found" |
    LC_ALL=C sort -u > "$work/on-disk"
docker compose exec -T database psql -qAtU null9 -d null9 -v ON_ERROR_STOP=1 \
    -c "SELECT id FROM files UNION SELECT file_id FROM report_files WHERE kept
        UNION SELECT id FROM gifs" < /dev/null > "$work/ids"
LC_ALL=C sort "$work/ids" > "$work/known"
LC_ALL=C comm -23 "$work/on-disk" "$work/known" > "$work/leftover"

count=$(wc -l < "$work/leftover")
if [ "$count" -eq 0 ]; then
    echo "There are no leftover files."
    exit 0
fi
printf 'Files that no message holds: %s. Type yes to delete them for good: ' "$count"
read -r answer || answer=
if [ "$answer" != yes ]; then
    echo "Nothing was deleted."
    exit 1
fi
while read -r id; do
    rm -f "files/${id#"${id%??}"}/$id" "files/kept/$id"
done < "$work/leftover"
echo "Deleted."
