#!/bin/sh
# Backs up the server every night, and tries out the newest backup every week. compose.yaml
# runs it in a container without network, once backups.sh turned it on.
#
#   nightly/backups/<time>/  one backup: the database, the list of its files, and checksums
#   nightly/files/           the shared files of all backups. Each has a name of its own that
#                            is never used again, so one copy is enough
#   nightly/status/state     how the last ones went. The Null9 server reads it, to warn the host
#   nightly/status/on        since when the backups are on. backups.sh deletes it
#
# The second folder, /copy, looks the same. Whatever goes wrong is told in one fixed word, and
# never with a database's own message, which could hold a piece of what people wrote.
set -u
umask 077

store=/nightly
copy=/copy
live=/files
test=/var/lib/postgresql/data/test
socket=/var/run/postgresql
state=$store/status/state

# The owner's number from settings.env, or ours if it makes no sense.
# Without zeros in front, which would make it octal.
number() { case $1 in '' | *[!0-9]* | ???????????????*) echo "$2" ;; *) echo "$1" | sed 's/^0*\(.\)/\1/' ;; esac; }
days=$(number "${NULL9_BACKUP_DAYS:-}" 7)
weeks=$(number "${NULL9_BACKUP_WEEKS:-}" 4)
hour=$(number "${NULL9_BACKUP_HOUR:-}" 3)
# Space that stays free on every disk.
spare=$(number "${NULL9_BACKUP_SPARE_MB:-}" 2048)
patience=$(number "${NULL9_BACKUP_WAIT:-}" 3600)
[ "$days" -gt 0 ] || days=1

# Left out, as in a backup by hand. See "Back up and restore" in docs/self-hosting.md.
dump() {
    pg_dump -h /database -U null9 -Fc --exclude-table-data=call_groups --exclude-table-data='direct_*' "$@" null9
}
# How many rows each table has, apart from the ones that dump leaves out.
counts="SELECT format('SELECT %L, count(*) FROM %I.%I', tablename, schemaname, tablename)
    FROM pg_tables WHERE schemaname = 'public' AND tablename <> 'call_groups' AND tablename NOT LIKE 'direct\\_%'
    ORDER BY tablename"
# Writes a query for the size and path of every file that is on the disk. A GIF of a server is
# there once, however many messages it is in. What only a report still holds is in a folder of
# its own. Databases from before 0.5 have neither. The same is in spare-parts.sh.
stored="SELECT CASE WHEN to_regclass('public.gifs') IS NULL OR to_regclass('public.report_files') IS NULL
    THEN 'SELECT size, right(id::text, 2) || ''/'' || id FROM files WHERE uploaded'
    ELSE 'SELECT size, right(id::text, 2) || ''/'' || id FROM files WHERE uploaded AND gif_id IS NULL
        UNION ALL SELECT size, right(id::text, 2) || ''/'' || id FROM gifs
        UNION ALL SELECT DISTINCT size, ''kept/'' || file_id FROM report_files k WHERE kept
            AND NOT EXISTS (SELECT FROM files f WHERE f.id = k.file_id AND f.gif_id IS NULL)' END"

log() { echo "$(date -u +%FT%TZ) $*" >&2; }
now() { date +%s; }
get() { sed -n "s/^$1=//p" "$state" 2> /dev/null | tail -n 1; }
name_form='2[0-9]{3}-[0-9]{2}-[0-9]{2}T[0-9]{6}Z'
# shellcheck disable=SC2010 # Only our own names pass.
names() { ls "$1/backups" 2> /dev/null | grep -Ex "$name_form"; }
newest() { names "$store" | tail -n 1; }

# Never writes to the real database.
real() { PGOPTIONS='-c default_transaction_read_only=on' psql -h /database -U null9 -d null9 -XqAt -F ' ' -v ON_ERROR_STOP=1 "$@" 2> /dev/null; }
tried() { psql -h "$socket" -XqAt -F ' ' -v ON_ERROR_STOP=1 "$@" 2> /dev/null; }

# The paths of those files, asked with one of the two above.
paths() { echo "$stored \\gexec" | "$@" | cut -d ' ' -f 2 | sort; }

# Whether a folder's disk has room for so many bytes.
has_room() {
    free=$(df -Pk "$1" | awk 'NR == 2 { print $4 }')
    [ "${free:-0}" -ge $(($2 / 1024 + spare * 1024)) ]
}

# Remembers how something went, as pairs of a key and a value.
note() {
    [ ! -e "$state" ] || cp "$state" /tmp/state.$$ || return 1
    while [ $# -gt 0 ]; do
        { grep -v "^$1=" /tmp/state.$$; echo "$1=$2"; } > /tmp/state.$$.new 2> /dev/null
        mv /tmp/state.$$.new /tmp/state.$$
        shift 2
    done
    cp /tmp/state.$$ "$state.new" && mv "$state.new" "$state"
}

# Reads names, and prints those to keep, newest first: the newest of each of the last days,
# and the newest of each of the last weeks.
keep() {
    last_day='' last_week='' of_days=0 of_weeks=0
    sort -r | while read -r name; do
        day=${name%%T*} kept=false
        week=$(date -u -d "$day 12:00" +%G-%V)
        if [ "$day" != "$last_day" ]; then
            last_day=$day of_days=$((of_days + 1))
            [ "$of_days" -gt "$days" ] || kept=true
        fi
        if [ "$week" != "$last_week" ]; then
            last_week=$week of_weeks=$((of_weeks + 1))
            [ "$of_weeks" -gt "$weeks" ] || kept=true
        fi
        [ "$kept" = false ] || echo "$name"
    done
}

# Deletes old backups in a folder, and the files that only they had.
thin() {
    names "$1" | keep | sort > /tmp/kept
    [ -s /tmp/kept ] || return 0
    names "$1" | comm -23 - /tmp/kept | while read -r old; do rm -rf "${1:?}/backups/${old:?}"; done
    sweep "$1"
}
sweep() {
    rm -rf "$1/backups/.new"
    # Deletes nothing unless it knows for sure what is still needed. A drive can fail for a
    # moment, and then it looks as if there were no backups.
    ls "$1/backups" > /tmp/names 2> /dev/null || return 0
    grep -Ex "$name_form" /tmp/names > /tmp/ours || return 0
    : > /tmp/lists || return 0
    while read -r one; do
        cat "$1/backups/$one/files" >> /tmp/lists 2> /dev/null || return 0
    done < /tmp/ours
    cut -c 67- /tmp/lists > /tmp/unsorted && sort -u /tmp/unsorted > /tmp/listed || return 0
    (cd "$1/files" && find . -type f) | sed 's|^\./||' | sort | comm -23 - /tmp/listed | while read -r old; do
        rm -f "$1/files/${old:?}"
    done
}

# Reads "size path", and copies those files from one folder to another. Only a complete file
# gets its name.
take() {
    while read -r _ path; do
        mkdir -p "$2/${path%/*}" && cp "$1/$path" "$2/$path.new" 2> /dev/null && mv "$2/$path.new" "$2/$path" && continue
        rm -f "$2/$path.new"
        # Someone may have deleted it just now.
        [ ! -e "$1/$path" ] || return 1
    done
}
# "size path" of every file in a folder.
sizes() { (cd "$1" && find . -type f -exec stat -c '%s %n' {} +) | sed 's|^\([0-9]*\) \./|\1 |'; }
total() { awk '{ sum += $1 } END { printf "%d\n", sum }' "$1"; }

# Each of these prints one word: ok, or what is wrong.

back_up() {
    exec 8> "$store/lock" 9< "$live"
    # restore.sh and clear-files.sh lock the second one.
    if ! flock -n 8 || ! flock -n 9; then echo busy; return; fi
    mkdir -p "$store/backups" "$store/files"
    write_backup
    sweep "$store"
}
write_backup() {
    # Two in one second would get the same name.
    while name=$(date -u +%Y-%m-%dT%H%M%SZ) && [ -e "$store/backups/$name" ]; do sleep 1; done
    new=$store/backups/.new
    rm -rf "$new"
    mkdir "$new" || { echo write; return; }
    size=$(real -c "SELECT pg_database_size('null9')") || { echo database; return; }
    has_room "$store" $((size * 3 / 2)) || { echo space; return; }
    # The rows are counted in exactly the state that the backup holds.
    export new
    real > /dev/null << END || { if real -c 'SELECT 1' > /dev/null; then echo write; else echo database; fi; return; }
BEGIN ISOLATION LEVEL REPEATABLE READ;
SELECT pg_export_snapshot() AS snapshot \\gset
\\setenv SNAPSHOT :snapshot
\\! sh /backup.sh dump
\\o $new/counts
$counts \\gexec
\\o /tmp/known
$stored \\gexec
\\o
COMMIT;
END
    if [ ! -s "$new/database" ] || [ ! -e /tmp/dumped ] || [ ! -s "$new/counts" ]; then echo write; return; fi

    # What an earlier backup has already, with its checksum from then.
    sizes "$store/files" > /tmp/have
    names "$store" | while read -r old; do cat "$store/backups/$old/files"; done > /tmp/sums
    awk -v files="$new/files" '
        FILENAME == "/tmp/sums" { sum[substr($0, 67)] = substr($0, 1, 64); next }
        FILENAME == "/tmp/have" { have[$0]; next }
        ($0 in have) && ($2 in sum) { print sum[$2] "  " $2 > files; next }
        { print }' /tmp/sums /tmp/have /tmp/known > /tmp/needed || { echo write; return; }
    has_room "$store" "$(total /tmp/needed)" || { echo space; return; }
    : > /tmp/lost
    while read -r bytes path; do
        # The checksum is of the original, so that a test can tell if the copy went wrong.
        if [ "$(stat -c %s "$live/$path" 2> /dev/null)" = "$bytes" ] && sum=$(sha256sum < "$live/$path") &&
            echo "$bytes $path" | take "$live" "$store/files"; then
            if [ -e "$store/files/$path" ]; then echo "${sum%% *}  $path"; continue; fi
        elif [ "$(stat -c %s "$live/$path" 2> /dev/null)" = "$bytes" ]; then
            echo broken
            break
        fi
        echo "$path" >> /tmp/lost
    done < /tmp/needed > /tmp/taken
    ! grep -qx broken /tmp/taken || { echo write; return; }
    # What the server itself is missing, also if an earlier backup had it. Files that someone
    # deleted in the meantime don't count.
    sizes "$live" | sort > /tmp/there
    sort /tmp/known | comm -23 - /tmp/there | cut -d ' ' -f 2 | sort > /tmp/gone
    paths real > /tmp/still || { echo database; return; }
    gone=$(comm -12 /tmp/gone /tmp/still | wc -l)
    if ! { cat /tmp/taken >> "$new/files" && cp /tmp/lost "$new/lost" && echo "$size" > "$new/size" &&
        (cd "$new" && sha256sum database files counts lost size > sums && sha256sum -c -s sums) &&
        sync && mv "$new" "$store/backups/$name"; }; then echo write; return; fi
    thin "$store"
    log "made $name"
    note files_lost "$gone"
    echo ok
}

copy_out() {
    exec 8> "$store/lock"
    flock -n 8 || { echo busy; return; }
    name=$(newest)
    [ -n "$name" ] || { echo none; return; }
    # backups.sh put this there. Without it, the disk is not there, and this is only the
    # empty folder where it should be.
    [ -f "$copy/null9-backups" ] || { echo missing; return; }
    mkdir -p "$copy/backups" "$copy/files" || { echo write; return; }
    case $(stat -c %a "$copy/backups")$(stat -c %a "$copy/files") in *00*00) ;; *) echo open; return ;; esac
    write_copy
    sweep "$copy"
}
write_copy() {
    from=$store/backups/$name
    rm -rf "$copy/backups/.new"
    sizes "$copy/files" > /tmp/have
    sizes "$store/files" > /tmp/all
    awk 'FILENAME == "/tmp/have" { have[$0]; next } FILENAME == "/tmp/all" { size[$2] = $1; next }
        { path = substr($0, 67); line = (size[path] + 0) " " path; if (!(line in have)) print line }' \
        /tmp/have /tmp/all "$from/files" > /tmp/needed
    has_room "$copy" $(($(total /tmp/needed) + $(stat -c %s "$from/database"))) || { echo space; return; }
    take "$store/files" "$copy/files" < /tmp/needed || { echo write; return; }
    if [ ! -d "$copy/backups/$name" ]; then
        if ! { mkdir "$copy/backups/.new" && cp "$from"/* "$copy/backups/.new/" &&
            (cd "$copy/backups/.new" && sha256sum -c -s sums) && sync &&
            mv "$copy/backups/.new" "$copy/backups/$name"; }; then echo write; return; fi
    fi
    thin "$copy"
    log "copied $name"
    echo ok
}

# Whether everything that backup $2 in folder $1 lists is there and unchanged. Takes away a
# damaged file that folder $3 has too, so that the next backup brings a good one.
is_whole() {
    (cd "$1/backups/$2" && sha256sum -c -s sums) 2> /dev/null || { echo damaged; return; }
    whole=ok
    while read -r sum path; do
        if [ ! -e "$1/files/$path" ]; then
            whole=file-missing
        elif [ "$(sha256sum < "$1/files/$path")" != "$sum  -" ]; then
            whole=file-damaged
            [ ! -e "$3/$path" ] || rm -f "$1/files/$path"
        fi
    done < "$1/backups/$2/files"
    echo "$whole"
}

try_out() {
    exec 8> "$store/lock"
    flock -n 8 || { echo busy; return; }
    name=$(newest)
    [ -n "$name" ] || { echo none; return; }
    word=$(is_whole "$store" "$name" "$live")
    if [ "$word" = ok ]; then
        clear_test
        word=$(restore_and_ask "$store/backups/$name")
        clear_test
    fi
    log "tried $name: $word"
    echo "$word"
}
clear_test() {
    [ ! -e "$test/postmaster.pid" ] || pg_ctl -D "$test" -m immediate -w stop > /dev/null 2>&1 8>&-
    rm -rf "$test"
}
restore_and_ask() {
    has_room "${test%/*}" $(($(cat "$1/size") * 3)) || { echo space; return; }
    # A database server of its own, that lives only for this.
    if ! initdb -D "$test" -U postgres -A trust > /dev/null 2>&1 ||
        ! pg_ctl -D "$test" -w -t 120 -l /dev/null start > /dev/null 2>&1 8>&- \
            -o "-c listen_addresses= -c unix_socket_directories=$socket -c fsync=off -c wal_level=minimal -c max_wal_senders=0 -c max_wal_size=256MB" ||
        ! tried -U postgres -d postgres -c "CREATE ROLE null9 LOGIN" -c "CREATE DATABASE null9 OWNER null9"; then
        echo start
        return
    fi
    pg_restore -h "$socket" -U null9 -d null9 --exit-on-error < "$1/database" > /dev/null 2>&1 || { echo restore; return; }
    { echo "$counts \\gexec" | tried -U null9 -d null9; } > /tmp/counted
    cmp -s "$1/counts" /tmp/counted || { echo counts; return; }
    { cut -c 67- "$1/files"; cat "$1/lost"; } | sort > /tmp/listed
    paths tried -U null9 -d null9 | comm -23 - /tmp/listed > /tmp/unlisted
    [ ! -s /tmp/unlisted ] || { echo file-missing; return; }
    # The Null9 server in the other container waits for this table, and answers in it.
    tried -U null9 -d null9 -c "CREATE SCHEMA backup_check" -c "CREATE TABLE backup_check.answer (said text NOT NULL)" ||
        { echo start; return; }
    until=$(($(now) + patience))
    while [ "$(now)" -lt "$until" ]; do
        case $(tried -U null9 -d null9 -c "SELECT said FROM backup_check.answer") in
            # The server was updated, and its check was not yet. The rest was fine.
            ok | older) echo ok; return ;;
            ?*) echo server; return ;;
        esac
        sleep 1
    done
    echo no-answer
}

# The same three, with what became of them kept for later.

do_backup() {
    word=$(back_up)
    # Nothing is wrong when a backup is only in the way of something else.
    [ "$word" != busy ] || return 1
    if [ "$word" = ok ]; then
        note backup_tried "$(now)" backup_at "$(now)" backup_problem ''
    else
        note backup_tried "$(now)" backup_problem "$word"
        return 1
    fi
}
do_copy() {
    copy_word=$(copy_out)
    [ "$copy_word" != busy ] || return 1
    if [ "$copy_word" = ok ]; then
        note copy_tried "$(now)" copy_at "$(now)" copy_problem ''
    else
        note copy_tried "$(now)" copy_problem "$copy_word"
        return 1
    fi
}
do_test() {
    word=$(try_out)
    [ "$word" != busy ] || return 1
    if [ "$word" != ok ]; then
        note test_tried "$(now)" test_problem "$word"
        return 1
    fi
    note test_tried "$(now)" test_at "$(now)" test_problem ''
}
# The second folder is looked through at the same time.
test_copy() {
    [ -n "${NULL9_BACKUP_COPY:-}" ] && [ -f "$copy/null9-backups" ] || return 0
    there=$(names "$copy" | tail -n 1)
    [ -n "$there" ] || return 0
    copy_word=$(is_whole "$copy" "$there" "$store/files")
    [ "$copy_word" != ok ] || return 0
    [ "$copy_word" != damaged ] || rm -rf "$copy/backups/${there:?}"
    note copy_problem damaged
    return 1
}

explain() {
    case $1 in
        busy) echo "a backup, a test or restore.sh is already running" ;;
        none) echo "there is no backup yet" ;;
        space) echo "there is not enough space on the disk" ;;
        database) echo "the database did not answer" ;;
        write) echo "it could not be written" ;;
        missing) echo "it is not there, so look at its disk" ;;
        open) echo "other people on this machine could read it" ;;
        damaged) echo "it is damaged" ;;
        file-damaged) echo "a shared file in it is damaged" ;;
        file-missing) echo "a shared file is missing in it" ;;
        start) echo "a database for the test did not start" ;;
        restore) echo "it could not be restored" ;;
        counts) echo "it does not have as many rows as the server had" ;;
        server) echo "the Null9 server does not run on it" ;;
        no-answer) echo "the Null9 server's check did not answer" ;;
    esac
}
when() { if [ "$(number "$1" 0)" = 0 ]; then echo never; else date -d "@$1" '+%Y-%m-%d %H:%M'; fi; }
tell_lost() {
    echo "The server's own disk is missing $(get files_lost) shared file(s). If an earlier backup had"
    echo "them, they are in the new one too, and restore.sh brings them back."
}
status() {
    echo "Last backup: $(when "$(get backup_at)")"
    [ -z "$(get backup_problem)" ] || echo "Last try, $(when "$(get backup_tried)"): no backup, because $(explain "$(get backup_problem)")"
    [ "$(number "$(get files_lost)" 0)" = 0 ] || tell_lost
    if [ -n "$(get test_problem)" ]; then
        echo "Last test, $(when "$(get test_tried)"): FAILED, $(explain "$(get test_problem)")"
        echo "Last good test: $(when "$(get test_at)")"
    elif [ -n "$(get test_at)" ]; then
        echo "Last test, $(when "$(get test_at)"): it works"
    else
        echo "Last test: never"
    fi
    if [ -z "${NULL9_BACKUP_COPY:-}" ]; then
        echo "Second folder: none, so a broken disk takes the backups with it"
    else
        echo "Second folder: last copy $(when "$(get copy_at)")"
        [ -z "$(get copy_problem)" ] || echo "Second folder: FAILED, $(explain "$(get copy_problem)")"
    fi
    echo "Kept: the last $days days and $weeks weeks"
}

# Any of these goes on at night only if nobody is in its way.
run() {
    trap 'exit 0' TERM INT
    clear_test
    [ -s "$store/status/on" ] || now > "$store/status/on"
    if [ -z "${NULL9_BACKUP_COPY:-}" ]; then
        note copy_since '' copy_at '' copy_problem ''
    elif [ -z "$(get copy_since)" ]; then
        note copy_since "$(now)"
    fi
    copy_first=true
    while :; do
        # The day whose night it is.
        today=$(date +%F)
        [ "$(date +%H)" -ge "$hour" ] || today=$(date -d "@$(($(now) - 86400))" +%F)
        waited=$(($(now) - $(number "$(get backup_tried)" 0)))
        if [ "$(get night)" != "$today" ] && { [ -z "$(get backup_problem)" ] || [ "$waited" -ge 3600 ]; }; then
            if do_backup; then
                note night "$today"
                copy_first=true
                # Weekly, and again after each new backup while it fails.
                if [ -n "$(get test_problem)" ] || [ $(($(now) - $(number "$(get test_at)" 0))) -ge 590000 ]; then
                    do_test
                    test_copy
                fi
            fi
        fi
        if [ -n "${NULL9_BACKUP_COPY:-}" ] && [ -n "$(newest)" ] &&
            { [ ! -d "$copy/backups/$(newest)" ] || [ -n "$(get copy_problem)" ]; } &&
            { [ "$copy_first" = true ] || [ $(($(now) - $(number "$(get copy_tried)" 0))) -ge 3600 ]; }; then
            # A disk that was connected later is only seen after a restart, which Docker does.
            if [ "$copy_first" = false ] && [ "$(get copy_problem)" = missing ]; then exit 1; fi
            do_copy
        fi
        copy_first=false
        sleep 30 &
        wait $!
    done
}

# PostgreSQL wants a name for the user that it runs as.
echo "null9:x:$(id -u):$(id -g)::/tmp:/bin/sh" > /tmp/passwd
echo "null9:x:$(id -g):" > /tmp/group
export LD_PRELOAD=/usr/lib/libnss_wrapper.so NSS_WRAPPER_PASSWD=/tmp/passwd NSS_WRAPPER_GROUP=/tmp/group

case ${1:-} in
    run) run ;;
    now)
        if ! do_backup; then echo "No backup, because $(explain "$word")."; exit 1; fi
        echo "The backup is made: deploy/nightly/backups/$(newest)"
        [ "$(number "$(get files_lost)" 0)" = 0 ] || tell_lost
        [ -n "${NULL9_BACKUP_COPY:-}" ] || exit 0
        if ! do_copy; then echo "It is not in the second folder: $(explain "$copy_word")."; exit 1; fi
        echo "It is copied to the second folder too."
        ;;
    test)
        if ! do_test; then echo "The newest backup did not pass: $(explain "$word")."; exit 1; fi
        if ! test_copy; then echo "The newest backup works, but the one in the second folder is damaged."; exit 1; fi
        echo "The newest backup was restored for a test, and it works."
        ;;
    status) status ;;
    keep) keep ;;
    # Called by write_backup, in the middle of its transaction.
    dump)
        rm -f /tmp/dumped
        dump --snapshot="$SNAPSHOT" > "$new/database" 2> /dev/null && touch /tmp/dumped
        ;;
    *) exit 2 ;;
esac
