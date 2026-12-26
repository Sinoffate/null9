#!/bin/sh
# Deletes shared files that the database doesn't know about, as a restored backup can
# leave behind. It shows how many there are and asks first.
set -eu
cd "$(dirname "$0")"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' INT TERM

# The files on disk are listed first, because the database knows about every file before
# it is uploaded. So one that is shared at this moment is never mistaken for a leftover.
# Uploads in progress are in files/partial, which this leaves alone.
find files -mindepth 2 -maxdepth 2 -type f -path 'files/??/*' > "$work/found"
sed -nE 's|^files/../([0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12})$|\1|p' "$work/found" |
    LC_ALL=C sort > "$work/on-disk"
docker compose exec -T database psql -qAtU null9 -d null9 -v ON_ERROR_STOP=1 \
    -c "SELECT id FROM files" < /dev/null > "$work/ids"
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
    # The folder is named after the last two characters of the file's name.
    rm -f "files/${id#"${id%??}"}/$id"
done < "$work/leftover"
echo "Deleted."
