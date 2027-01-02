#!/bin/sh
# The part of test.sh about backups.sh. It runs in the middle of that, with a server that has
# an account, a message, a shared file ($file, in $text on $server) and another one that only
# a report still holds ($reported).
# shellcheck disable=SC2154 # test.sh sets these.

backup_fail() {
    echo "FAIL: $1" >&2
    exit 1
}
in_backup() { docker compose exec -T "$@"; }
# What a command said has to match, and whether it worked: yes or no.
says() {
    what=$1 worked=$2 wanted=$3
    shift 3
    if said=$("$@" 2>&1); then did=yes; else did=no; fi
    if [ "$did" != "$worked" ] || ! printf %s "$said" | grep -Eq -e "$wanted"; then
        backup_fail "$what: expected '$wanted' ($worked), got ($did): $said"
    fi
    echo "ok: $what"
}
# Some versions of Docker Compose, such as 2.38, can't wait for a part without a health check,
# which backup-check is.
start_again() {
    if ! docker compose up -d 2>/dev/null || ! docker compose up -d --wait server livekit caddy 2>/dev/null; then
        backup_fail "the server does not start again"
    fi
}
# What the Null9 server tells its host has to match. It looks when it starts, then once a minute.
host_sees() {
    docker compose restart server 2>/dev/null
    tries=0
    until seen=$(curl -s --fail --cacert "$work/ca.crt" -H "Authorization: Bearer $session" "https://$site/api/v1/health"); do
        tries=$((tries + 1))
        [ "$tries" -lt 30 ] || backup_fail "the server does not say how the machine does"
        sleep 1
    done
    printf %s "$seen" | grep -Eq -e "$2" || backup_fail "the host does not see $1: $seen"
    echo "ok: the host sees $1"
}
part() { docker compose ps -q "$1"; }
# Arch Linux has no cmp until something installs it.
same() { [ -s "$1" ] && [ "$(sha256sum < "$1")" = "$(sha256sum < "$2")" ]; }
# The files that the newest backup shares with the others.
kept_file() { echo "$1/files/$(printf %s "$file" | tail -c 2)/$file"; }
newest() { find "$1/backups" -mindepth 1 -maxdepth 1 -name '2*Z' | sort | tail -n 1; }

[ -z "$(docker compose ps -aq --all backup backup-check 2>/dev/null)" ] ||
    backup_fail "backups are on before anyone turned them on"
# The update helper of an older version compares this line, and refuses to update if there
# are two of them.
[ "$(grep -c '^ *image: postgres:' compose.yaml)" = 1 ] ||
    backup_fail "compose.yaml needs exactly one line that starts with 'image: postgres:'"
images=$(sed -n 's/^ *image: "\{0,1\}\(postgres:[^" ]*\)"\{0,1\}$/\1/p' compose.yaml)
if [ "$(echo "$images" | wc -l)" != 2 ] || [ "$(echo "$images" | sort -u | wc -l)" != 1 ]; then
    backup_fail "the backups need the same PostgreSQL as the database"
fi

says "backups can be turned on" yes '^On' ./backups.sh on
tries=0
until ./backups.sh status | grep -q 'Last test.*: it works'; do
    tries=$((tries + 1))
    [ "$tries" -lt 90 ] || backup_fail "no backup was made and tested by itself: $(./backups.sh status)"
    sleep 1
done
echo "ok: the first backup is made and tested at once"
docker compose logs backup | grep -Eq 'made 2[0-9-]+T[0-9]+Z' || backup_fail "the log does not name the backups"

for name in backup backup-check; do
    seen=$(docker inspect --format '{{.HostConfig.NetworkMode}} {{.HostConfig.ReadonlyRootfs}} {{.HostConfig.CapDrop}} {{.Config.User}}' "$(part "$name")")
    [ "$seen" = "none true [ALL] $(stat -c %u:%g secrets/livekit-keys.yaml)" ] || backup_fail "$name may do too much: $seen"
    if docker inspect --format '{{range .Mounts}}{{.Source}} {{end}}' "$(part "$name")" | grep -q -e docker.sock -e secrets; then
        backup_fail "$name can reach Docker or the keys"
    fi
done
if docker inspect --format '{{range .Mounts}}{{.Name}} {{end}}' "$(part backup-check)" | grep -q database; then
    backup_fail "the check of a backup can reach the real database"
fi
echo "ok: the backup program has no network, no control over Docker and no keys"


private() {
    [ -z "$(find "$1" \( -perm /077 -o ! -user "$(stat -c %u secrets/livekit-keys.yaml)" \) -print)" ]
}
private nightly || backup_fail "someone else could read the backups: $(find nightly -perm /077 -ls)"
backup=$(newest nightly)
inside=$(docker run --rm -i --network none --entrypoint pg_restore "$postgres_image" -l < "$backup/database")
if ! echo "$inside" | grep -q 'TABLE DATA public messages ' || ! echo "$inside" | grep -q 'TABLE public direct_groups ' ||
    echo "$inside" | grep -q -e 'TABLE DATA public direct_' -e 'TABLE DATA public call_groups '; then
    backup_fail "a backup does not hold what one by hand does: $inside"
fi
same "$(kept_file nightly)" "$(kept_file .)" || backup_fail "the shared file is not in the backup"
same "nightly/$reported" "$reported" || backup_fail "the file that only a report holds is not in the backup"
if grep -rqF -e "$two_factor_key" -e "$signing_key" nightly; then backup_fail "a key is in the backup"; fi
echo "ok: a backup is private, and holds the same as one by hand"

first=$(stat -c '%i %Y' "$(kept_file nightly)")
sleep 1
says "another backup can be made now" yes 'made' ./backups.sh now
if [ "$first" != "$(stat -c '%i %Y' "$(kept_file nightly)")" ] || [ "$(find nightly/files -type f | wc -l)" != 2 ]; then
    backup_fail "a file that did not change was copied again"
fi
[ "$backup" != "$(newest nightly)" ] || backup_fail "there is no new backup"
echo "ok: a file that did not change takes no more space"
backup=$(newest nightly)

# Two each day for 60 days. December 30 is a Wednesday.
thinned=$(for day in $(seq 0 59); do
    date -u -d "2026-12-30 -$day days" '+%Y-%m-%dT030000Z%n%Y-%m-%dT120000Z'
done | in_backup backup sh /backup.sh keep | tr '\n' ' ')
wanted="2026-12-30T120000Z 2026-12-29T120000Z 2026-12-28T120000Z 2026-12-27T120000Z 2026-12-26T120000Z 2026-12-25T120000Z 2026-12-24T120000Z 2026-12-20T120000Z 2026-12-13T120000Z "
[ "$thinned" = "$wanted" ] || backup_fail "wrong backups are kept: $thinned"
fewer=$(for day in 30 29 28; do echo "2026-12-${day}T030000Z"; done |
    in_backup -e NULL9_BACKUP_DAYS=2 -e NULL9_BACKUP_WEEKS=1 backup sh /backup.sh keep | wc -l)
[ "$fewer" = 2 ] || backup_fail "the owner's numbers don't count: $fewer"
echo "ok: 7 days and 4 weeks are kept, or what the owner set"

mkdir -p nightly/backups/2020-01-01T030000Z nightly/files/aa
cp "$backup"/* nightly/backups/2020-01-01T030000Z/
only_old=aa/00000000-0000-4000-8000-0000000000aa
echo "$(echo old | sha256sum | cut -d ' ' -f 1)  $only_old" >> nightly/backups/2020-01-01T030000Z/files
echo old > "nightly/files/$only_old"
mkdir nightly/backups/.new
chown -R --reference=secrets/livekit-keys.yaml nightly
says "old backups make room" yes 'made' in_backup -e NULL9_BACKUP_WEEKS=1 -e NULL9_BACKUP_DAYS=1 backup sh /backup.sh now
if [ "$(ls -A nightly/backups)" != "$(basename "$(newest nightly)")" ] || [ -e "nightly/files/$only_old" ] ||
    [ ! -e "$(kept_file nightly)" ]; then
    backup_fail "wrong things are left: $(find nightly)"
fi
echo "ok: files go with the last backup that has them"

# As when a network drive fails for a moment. As root, only the container feels this.
chmod 300 nightly/backups
says "a folder that can't be listed" yes 'made' ./backups.sh now
chmod 700 nightly/backups
[ -e "$(kept_file nightly)" ] || backup_fail "the shared files are gone, because the backups could not be listed"
echo "ok: loses no shared files"
says "a number may start with zeros" yes 'made' in_backup -e NULL9_BACKUP_SPARE_MB=0008 backup sh /backup.sh now

# None of these may leave anything behind or lose the last good backup.
left=$(find nightly/backups nightly/files | sort)
unharmed() { [ "$left" = "$(find nightly/backups nightly/files | sort)" ] || backup_fail "$1 changed the backups: $(find nightly)"; }
says "a full disk is noticed before" no 'not enough space' in_backup -e NULL9_BACKUP_SPARE_MB=99999999999 backup sh /backup.sh now
unharmed "a full disk"
says "a disk that fills up while writing is noticed" no 'could not' in_backup backup sh -c 'ulimit -f 1; exec sh /backup.sh now'
unharmed "a disk that filled up"
says "a test needs space too" no 'not enough space' in_backup -e NULL9_BACKUP_SPARE_MB=99999999999 backup sh /backup.sh test
says "restore.sh and a backup never run together" no 'running' flock files ./backups.sh now
unharmed "restore.sh"
docker compose stop database 2>/dev/null
says "a missing database is noticed" no 'database' ./backups.sh now
unharmed "a missing database"
says "the status says so" yes 'Last try.*database' ./backups.sh status
start_again
host_sees "a backup that failed" '"backups":\{"last":"2[^}]*"problem":"database".*"about":"backup",[^}]*"level":"watch"'

backup=$(newest nightly)
real=$(docker compose exec -T database psql -qAtU postgres -c 'SELECT datname FROM pg_database ORDER BY 1')
says "a good backup passes" yes 'it works' ./backups.sh test
[ "$real" = "$(docker compose exec -T database psql -qAtU postgres -c 'SELECT datname FROM pg_database ORDER BY 1')" ] ||
    backup_fail "a test changed the real databases"
[ -z "$(in_backup backup ls -A /var/lib/postgresql/data)" ] || backup_fail "a test left its database behind"
echo "ok: a test has a database of its own, and throws it away"

cp -a "$backup" "$work/good"
# Somewhere in the middle.
printf damaged | dd of="$backup/database" bs=1 seek=5000 conv=notrunc 2>/dev/null
says "a damaged backup is noticed" no 'damaged' ./backups.sh test
if ./restore.sh "$backup" >/dev/null 2>&1; then backup_fail "restore.sh took a damaged backup"; fi
cp "$work/good/database" "$backup/database"
outside="$(printf hello | sha256sum | cut -d ' ' -f 1)  ../../outside"
echo "$outside" >> "$backup/files"
(cd "$backup" && sha256sum database files counts lost size > sums)
says "restore.sh writes only among the shared files" no 'not one that Null9 made' ./restore.sh "$backup"
cp "$work/good"/* "$backup/"
# As if damaged before anyone noted what it should be.
head -c 5000 "$work/good/database" > "$backup/database"
(cd "$backup" && sha256sum database files counts lost size > sums)
says "a backup that can't be restored is noticed" no 'could not be restored' ./backups.sh test
cp "$work/good/database" "$backup/database"
sed -i 's/^messages .*/messages 77/' "$backup/counts"
(cd "$backup" && sha256sum database files counts lost size > sums)
says "a missing message is noticed" no 'as many' ./backups.sh test
cp "$work/good"/* "$backup/"
rm "$(kept_file nightly)"
says "a missing file is noticed" no 'missing' ./backups.sh test
says "the next backup" yes 'made' ./backups.sh now
says "has the file again" yes 'it works' ./backups.sh test
rm "nightly/$reported"
says "so is a missing one of a report" no 'missing' ./backups.sh test
says "the next backup" yes 'made' ./backups.sh now
says "has that again too" yes 'it works' ./backups.sh test
echo jello > "$(kept_file nightly)"
says "a damaged file is noticed" no 'damaged' ./backups.sh test
says "the next backup" yes 'made' ./backups.sh now
same "$(kept_file nightly)" "$(kept_file .)" || backup_fail "a damaged file stays damaged"
docker compose stop backup-check 2>/dev/null
says "a check that never answers is noticed" no 'did not answer' in_backup -e NULL9_BACKUP_WAIT=5 backup sh /backup.sh test
docker compose start backup-check 2>/dev/null

mv "$(kept_file .)" "$work/lost"
says "a file that the server itself lost is told" yes '1 shared file' ./backups.sh now
mv "$work/lost" "$(kept_file .)"
says "and is no reason to fail" yes 'it works' ./backups.sh test

# It is on the disk once. A message with it has no file of its own, which must not count as lost.
gif=00000000-0000-4000-8000-0000000000ab
mkdir -p files/ab
echo gif > "files/ab/$gif"
chown -R --reference=secrets/livekit-keys.yaml files/ab
docker compose exec -T database psql -q -U null9 -d null9 -v ON_ERROR_STOP=1 -c "
    INSERT INTO gifs (id, server_id, name, added_by, size)
        SELECT '$gif', id, 'Dance', owner_id, 4 FROM servers LIMIT 1;
    INSERT INTO files (id, channel_id, uploader_id, name, size, uploaded, gif_id)
        SELECT gen_random_uuid(), c.id, g.added_by, 'Dance.gif', 4, true, g.id
        FROM gifs g JOIN channels c USING (server_id) LIMIT 1"
says "a backup with a GIF of a server" yes 'made' ./backups.sh now
same "nightly/files/ab/$gif" "files/ab/$gif" || backup_fail "the GIF is not in the backup"
if [ -s "$(newest nightly)/lost" ] || echo "$said" | grep -q 'shared file'; then
    backup_fail "a message with a GIF counts as a lost file: $said"
fi
says "holds it, and works" yes 'it works' ./backups.sh test
docker compose exec -T database psql -q -U null9 -d null9 -v ON_ERROR_STOP=1 -c "
    DELETE FROM files WHERE gif_id IS NOT NULL;
    DELETE FROM gifs"
rm -f "files/ab/$gif"

copy=$work/second
mkdir "$copy"
if ./backups.sh on --copy-to "$work/nowhere" >/dev/null 2>&1 || ./backups.sh on --copy-to nightly >/dev/null 2>&1 ||
    ./backups.sh on --copy-to "$PWD/nightly" >/dev/null 2>&1; then
    backup_fail "backups.sh took a second folder that makes no sense"
fi
# On some machines, the folder for the test is on another disk already.
if [ "$(stat -c %d "$copy")" = "$(stat -c %d nightly)" ]; then
    says "a second folder on the same disk gets a warning" yes 'same disk' ./backups.sh on --copy-to "$copy"
else
    says "a second folder on another disk gets no warning" yes '^On' ./backups.sh on --copy-to "$copy"
    if echo "$said" | grep -q 'same disk'; then backup_fail "a warning about the same disk, for another one"; fi
fi
copy=$copy/null9-backups
says "a backup goes to the second folder too" yes 'copied' ./backups.sh now
if ! same "$(newest nightly)/database" "$(newest "$copy")/database" || ! same "$(kept_file "$copy")" "$(kept_file .)"; then
    backup_fail "the second folder has something else"
fi
private "$copy" || backup_fail "someone else could read the second folder: $(find "$copy" -ls)"
chmod 300 "$copy/backups"
says "a second folder that can't be listed" yes 'copied' ./backups.sh now
chmod 700 "$copy/backups"
[ -e "$(kept_file "$copy")" ] || backup_fail "the second folder lost its shared files, because it could not be listed"
echo "ok: loses no shared files either"
echo jello > "$(kept_file "$copy")"
says "damage in the second folder is noticed" no 'second folder' ./backups.sh test
host_sees "damage in the second folder" '"copy":\{"last":"2[^}]*"problem":"damaged".*"about":"backup_copy"'
says "and repaired" yes 'copied' ./backups.sh now
same "$(kept_file "$copy")" "$(kept_file .)" || backup_fail "the second folder stays damaged"
mv "$copy/null9-backups" "$work/marker"
says "a second folder that is not there is noticed" no 'second folder' ./backups.sh now
[ "$(newest nightly | xargs basename)" != "$(newest "$copy" | xargs basename)" ] ||
    backup_fail "something was written where the second disk should be"
mv "$work/marker" "$copy/null9-backups"

./setup.sh localhost >/dev/null < /dev/null
start_again
in_backup backup test -e /copy/null9-backups || backup_fail "setup.sh turned the backups off"
echo "ok: running setup again keeps the backups on"

api PATCH "/servers/$server" name '{"name":"After the nightly backup"}' >/dev/null
rm "$(kept_file .)" "$reported"
./backups.sh on >/dev/null
[ -n "$(in_backup backup printenv NULL9_BACKUP_COPY)" ] || backup_fail "turning it on again forgets the second folder"
./restore.sh "$copy/backups/$(newest "$copy" | xargs basename)" 2>/dev/null >/dev/null
sign_in
expect_name "a nightly backup can be restored, from the second folder too" Test
[ "$(curl -s --cacert "$work/ca.crt" -H "Authorization: Bearer $session" "https://$site/api/v1/files/$file")" = hello ] ||
    backup_fail "restore.sh did not bring back the shared file"
[ "$(docker compose exec -T server /null9-server report TEST file 1)" = reported ] ||
    backup_fail "restore.sh did not bring back the file that only a report holds"
echo "ok: with its shared files"
if docker compose logs backup backup-check | grep -qF -e hello -e tester -e "$password"; then
    backup_fail "something private is in the log of the backups"
fi

says "backups can be turned off" yes '^Off' ./backups.sh off
[ -z "$(docker compose ps -aq)" ] || [ -z "$(docker ps -aq --filter label=com.docker.compose.service=backup --filter label=com.docker.compose.project=null9-test)" ] ||
    backup_fail "the backup program still runs"
[ -n "$(newest nightly)" ] || backup_fail "turning backups off deleted them"
host_sees "that backups are off" '"backups":null'
if echo "$seen" | grep -q '"about":"backup'; then backup_fail "a warning about backups that are off: $seen"; fi
if docker inspect --format '{{range .Mounts}}{{.Source}} {{end}}' "$(part server)" | tr ' ' '\n' | grep -q '/nightly$'; then
    backup_fail "the server can reach the backups"
fi
