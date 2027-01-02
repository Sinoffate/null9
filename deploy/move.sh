#!/bin/sh
# Moves this server to another machine, in one file that only that machine can open. Run it as
# root, on the machine itself. See "Move to another machine" in docs/self-hosting.md, and
# docs/move-server.md.
set -eu

fail() {
    echo "Error: $1" >&2
    exit 1
}
usage() {
    cat >&2 <<EOF_USAGE
On the new machine, which has a Null9 that was never used:
  $0 receive                 Make a key, and a file to ask for the server with
  $0 open <file>             Put the server in place, and open its door
  $0 cancel                  Delete the key, and what was put in place
On the old one:
  $0 pack <request file> <folder> [--days <1 to 7>]
                                 Stop the server, and lock it into a file for the new machine
  $0 undo                    Turn the old server on again
  $0 erase                   Delete everything of the server here, after the move
On both:
  $0 status                  Whether the server here is off, and the word for it
EOF_USAGE
    exit 2
}

command=${1:-}
[ $# -eq 0 ] || shift
file='' folder='' days=''
case $command:$# in
    receive:0 | open:0 | cancel:0 | undo:0 | erase:0 | status:0 | pack:0) ;;
    open:1) file=$1 ;;
    pack:2 | pack:4)
        file=$1 folder=$2
        if [ $# -eq 4 ]; then
            [ "$3" = --days ] || usage
            case $4 in [1-7]) days=$4 ;; *) usage ;; esac
        fi
        ;;
    *) usage ;;
esac
# Before this goes to its own folder.
if [ -n "$file" ]; then
    if [ ! -f "$file" ] || [ ! -r "$file" ]; then fail "there is no file $file"; fi
    file=$(realpath "$file")
fi
if [ -n "$folder" ]; then
    [ -d "$folder" ] || fail "there is no folder $folder"
    folder=$(cd "$folder" && pwd -P)
fi
cd "$(dirname "$0")"
umask 077
[ "$(id -u)" -eq 0 ] || fail "run this as root, or with sudo"
# Every step of erasing can be the last one before the power goes.
if [ "$command" != erase ] || [ ! -e move/erasing ]; then
    [ -s .env ] || fail "run setup.sh first"
fi
for tool in flock sha256sum tar od realpath; do
    command -v "$tool" > /dev/null || fail "$tool is not installed"
done
tar --version | grep -q GNU || fail "the tar of this machine is not the one from GNU, which this needs"
docker version > /dev/null 2>&1 || fail "Docker is not running"
# shellcheck source=SCRIPTDIR/machine.sh
. ./machine.sh
address=

# --- The lock ---

# age, in one fixed version. What the system has may be older, and not know the keys that also
# hold against quantum computers. Its job in server-package.yml checks it for known faults.
age_version=v1.4.0
age_sum_x86_64=63d2f666efd5456eff86c956449ecb322f2b6eb6c5a5af4714ebb318650867cd
age_sum_aarch64=2d6f8a8c3eb30f365103993601a71fce71e57eeccf6a4c43c42192f899eab436
get_age() {
    case $(uname -m) in
        x86_64) arch=amd64 sum=$age_sum_x86_64 ;;
        aarch64) arch=arm64 sum=$age_sum_aarch64 ;;
        *) fail "there is no lock for this kind of processor" ;;
    esac
    mkdir -p move
    if [ ! -x "move/age-$age_version/age" ]; then
        rm -rf move/age-*
        mkdir move/age-new
        url=https://github.com/FiloSottile/age/releases/download/$age_version/age-$age_version-linux-$arch.tar.gz
        echo "Getting age $age_version, which locks the file."
        if command -v curl > /dev/null; then
            curl -fsSL -o move/age-new/archive "$url" || fail "could not get $url"
        else
            wget -q -O move/age-new/archive "$url" || fail "could not get $url"
        fi
        echo "$sum  move/age-new/archive" | sha256sum -c > /dev/null 2>&1 || {
            rm -rf move/age-new
            fail "what came from $url is not what it should be, so nothing was done"
        }
        tar -xzf move/age-new/archive -C move/age-new --strip-components 1 --no-same-owner age/age age/age-keygen
        rm move/age-new/archive
        mv move/age-new "move/age-$age_version"
    fi
    age=$here/move/age-$age_version/age
    "$age" --version > /dev/null 2>&1 || fail "programs can't run from $here/move. Is that disk mounted with noexec?"
}

# Half of a SHA-256, which is plenty, in groups that people can type.
check_of() { sha256sum < "$1" | cut -c 1-32 | sed 's/..../& /g; s/ $//'; }
# Asks for the check of a file, and never shows it. People say yes to "is this the same?".
has_check() {
    printf 'Type the check that the other machine shows: '
    IFS= read -r typed || typed=
    echo
    [ "$(printf %s "$typed" | tr -d ' -' | tr '[:upper:]' '[:lower:]')" = "$(check_of "$1" | tr -d ' ')" ]
}

# --- What both machines need ---

# The commands of the Null9 server that look only at what lies in move/look: the record, the key
# and the list of a machine that isn't set up yet.
in_look() {
    dc run --rm --no-deps -T -e "NULL9_MACHINE_NUMBER=$look_number" -e NULL9_SPARE_KEY_FILE=/look/spare-key \
        -e NULL9_MACHINES=/look/machines.json -v "$here/move/look:/look" "$@"
}
in_server() { dc run --rm --no-deps -T server "$@"; }
# State, number, group, word and record, from the server that runs here.
ask_standing() {
    state='' said_number='' said_group='' word='' said_record=''
    # shellcheck disable=SC2034 # Not each of them is needed each time.
    IFS=' ' read -r state said_number said_group word said_record <<EOF_SAID
$(dc exec -T server /null9-server standing < /dev/null 2> /dev/null || true)
EOF_SAID
}
# Waits until it is in one of these states.
wait_until() {
    left=$1
    shift
    while true; do
        ask_standing
        for wanted in "$@"; do [ "$state" != "$wanted" ] || return 0; done
        [ "$left" -gt 0 ] || return 1
        left=$((left - 1))
        sleep 1
    done
}
has_moved() { [ -n "$number" ] && [ -z "$(setting NULL9_MACHINE_ADDRESS)" ] && [ "$(in_charge)" != "$number" ]; }
newest_migration() { docker run --rm --network none "$project-server" newest-migration; }
is_whole() { case $1 in '' | *[!0-9]* | ????????????????*) return 1 ;; esac; }
field() { sed -n "s/^$2=//p" "$1" | head -n 1; }
megabytes() { echo "$(($1 / 1048576 + 1)) MB"; }
free_in() { df -Pk "$1" | awk 'NR == 2 { print $4 * 1024 }'; }
# The helper of app-updates.sh, which is a project of its own.
helper() { docker ps -aq --filter "label=com.docker.compose.project.working_dir=$here/updater"; }

# --- The old machine ---

# As Null9 names them, and nothing else that lies there.
shared_files() {
    find files -mindepth 2 -maxdepth 2 -type f |
        grep -Ex 'files/([0-9a-f]{2}|kept)/[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}' | LC_ALL=C sort || true
}
size_of() { tr '\n' '\0' < "$1" | xargs -0r stat -c %s | awk '{ sum += $1 } END { printf "%.0f", sum }'; }

# Everything goes on as before, unless the record is kept already.
go_back() {
    trap - EXIT INT TERM HUP
    if has_moved; then
        echo "The server is off here now, but there is no finished file yet. Go on with: $0 pack" >&2
        echo "Or turn it on again: $0 undo" >&2
        return 0
    fi
    [ ! -s move/packing/part ] || rm -f "$(cat move/packing/part)"
    rm -rf move/packing
    start || echo "Error: the server did not start again. See: docker compose logs" >&2
    helpers=$(helper)
    # shellcheck disable=SC2086 # One word for each.
    [ "$was_helping" != true ] || docker start $helpers > /dev/null || true
    echo "The server goes on here, as if nothing had happened." >&2
}

pack() {
    if [ -n "$number" ] && has_moved; then
        [ -s move/packing/part ] || fail "this server moved already. To turn it on again here: $0 undo"
        finish_pack
        return 0
    fi
    [ -n "$file" ] || usage
    [ ! -e move/key ] || fail "this machine is waiting for a server itself. If that is wrong: $0 cancel"
    if [ -n "$number" ] && [ "$(in_charge)" != "$number" ]; then
        fail "this machine is a spare. Do this on the machine in charge"
    fi
    # Left from one that was cut short. Nobody could use what it wrote.
    if [ -e move/packing ]; then
        [ ! -s move/packing/part ] || rm -f "$(cat move/packing/part)"
        rm -rf move/packing
        start || fail "the server did not start"
    fi

    # Everything that can fail comes before the server stops.
    [ "$(stat -c %s "$file")" -le 8192 ] || fail "that is no request file"
    mkdir -p move/packing
    cat "$file" > move/packing/request
    has_check move/packing/request || { rm -rf move/packing; fail "that is another check, so this may be another file. Nothing was changed"; }
    recipient=$(field move/packing/request key)
    wanted_domain=$(field move/packing/request domain)
    wanted_migration=$(field move/packing/request migration)
    if [ "$(head -n 1 move/packing/request)" != null9-move-request-1 ] || ! is_whole "$wanted_migration" ||
        ! printf %s "$recipient" | grep -Eqx 'age1pq1[0-9a-z]{1000,4000}'; then
        rm -rf move/packing
        fail "that is no request file that this version knows"
    fi
    rm -rf move/packing
    name=$(domain)
    [ "$wanted_domain" = "$name" ] || fail "the new machine is set up as $wanted_domain, and this server is $name. Run
setup.sh there with that name, and ./move.sh receive again"
    [ -z "$number" ] || wait_until 5 in_charge || fail "the server does not run. Start it with: docker compose up -d"
    [ -n "$(dc ps -q --status running database)" ] || fail "the server is not running. Start it with: docker compose up -d"
    newest=$(postgres -d null9 -c "SELECT max(version) FROM _sqlx_migrations" < /dev/null)
    is_whole "$newest" || fail "the database does not answer"
    [ "$wanted_migration" -ge "$newest" ] || fail "the Null9 on the new machine is older than this one. Update it there, and run
./move.sh receive again"
    if [ -n "$(setting NULL9_MACHINE_ADDRESS)" ]; then
        fail "this server has a spare, so nobody needs this. Add the new machine as a spare, let
it take over, and remove this one: ./spare.sh add"
    fi
    if [ -s secrets/new-two-factor-key ] || [ -s secrets/new-spare-key ] || [ -e spare/removing ]; then
        fail "removing a spare was cut short. See: ./spare.sh status"
    fi
    [ ! -e update/work ] || fail "an update is going on, or is stuck. Look at it in the app first"

    get_age
    database=$(postgres -d null9 -c "SELECT pg_database_size('null9')" < /dev/null)
    mkdir -p move/packing
    shared_files > move/packing/early
    files=$(size_of move/packing/early)
    need=$((files + database + files / 50 + 52428800))
    left=$(free_in "$folder")
    [ "$left" -gt "$need" ] || { rm -rf move/packing; fail "the folder for the file needs $(megabytes "$need") free, and has $(megabytes "$left")"; }
    need=$((database + 104857600))
    left=$(free_in .)
    [ "$left" -gt "$need" ] || { rm -rf move/packing; fail "this disk needs $(megabytes "$need") free, and has $(megabytes "$left")"; }
    # One day, and more if 16 Mbit/s over the internet and back to the disk would take half of it.
    [ -n "$days" ] || days=$((1 + (files + database) / 86400000000))
    [ "$days" -le 7 ] || days=7

    if [ -s settings.env ]; then
        near=$(sed -nE "s/^[[:space:]]*([A-Za-z0-9_]+)=.*([^0-9.]|^)(127|10|192\.168|172\.(1[6-9]|2[0-9]|3[01])|169\.254)\.[0-9]+.*/\1/p; s/^[[:space:]]*([A-Za-z0-9_]+)=.*(localhost|\.local|\.lan|\.internal|\.home).*/\1/p" settings.env | sort -u)
        if [ -n "$near" ]; then
            echo "These settings name an address near this machine. Look whether the new one reaches it too:"
            echo "$near" | sed 's/^/  /'
        fi
    fi
    for own in compose.override.yaml compose.override.yml game-servers.conf; do
        [ ! -f "$own" ] || echo "Your own $own stays here. Copy it by hand if the new machine needs it."
    done
    echo "This packs $(megabytes $((files + database))). The server is away from now until the new machine opens it. Writing"
    echo "the file takes about $(((files + database) / 3000000000 + 1)) minute(s), and carrying and opening it comes on top."
    echo "The file counts for $days day(s). If carrying it takes longer, stop here and add --days 7."
    printf 'Type the name of this server to go on: '
    IFS= read -r typed || typed=
    [ "$typed" = "$name" ] || { rm -rf move/packing; fail "that is not its name. Nothing was changed"; }
    # Their names never change what is in them, so this can come before the server stops.
    sums_of move/packing/early > move/packing/early-sums

    was_helping=false
    helpers=$(helper)
    [ -z "$helpers" ] || was_helping=$(docker inspect --format '{{.State.Running}}' "$(echo "$helpers" | head -n 1)")
    trap go_back EXIT
    trap 'exit 1' INT TERM HUP
    # What the server needs to look at a record at all.
    make_folders
    new_key spare-key
    if [ -z "$number" ]; then
        number=1
        write_settings "" "" ""
    fi
    make_list
    new=$(in_spares -c "SELECT nextval('numbers')")
    is_number "$new" || fail "there is no number for the new machine"
    in_spares -c "UPDATE machines SET name = '$name' WHERE moved OR number = $number" \
        -c "INSERT INTO machines (number, address, name, pin) VALUES ($number, '', '$name', '') ON CONFLICT DO NOTHING" \
        -c "INSERT INTO machines (number, address, name, pin, removed_at, moved) VALUES ($new, '', '$name', '', now(), true)"
    note

    echo "Stopping the server."
    # shellcheck disable=SC2086 # One word for each.
    [ -z "$helpers" ] || docker stop $helpers > /dev/null
    [ ! -e update/work ] || fail "an update began at the same moment"
    stop caddy livekit backup backup-check server || fail "the server did not stop"
    # Would it look at the record? It has to say so, and then it stops again.
    start --no-deps server || fail "the server does not start with a number"
    group=$(in_spares -c "SELECT group_id FROM sign_of_life")
    if ! wait_until 60 in_charge || [ "$said_number $said_group" != "$number $group" ]; then
        fail "the server does not say that it is in charge as machine $number"
    fi
    stop server || fail "the server did not stop"

    echo "Writing the file."
    in_server sign-move "$new" < /dev/null > move/packing/record 2> spare/log || { cat spare/log >&2; fail "the record could not be signed"; }
    for key in $(sh spare-parts.sh moved-keys); do
        [ ! -s "secrets/$key" ] || cat "secrets/$key" > "move/packing/$key"
    done
    [ ! -s settings.env ] || cat settings.env > move/packing/settings.env
    dc exec -T database pg_dump -U null9 -Fc --exclude-table-data=call_groups null9 < /dev/null > move/packing/database ||
        fail "the database could not be written"
    cat > move/packing/note <<EOF_NOTE
null9-move-1
group=$group
packed=$(date +%s)
hours=$((days * 24))
version=$(docker image inspect --format '{{index .Config.Labels "org.opencontainers.image.version"}}' "$project-server" 2> /dev/null | tr -cd 'A-Za-z0-9.-')
migration=$newest
database=$database
domain=$name
address=$(sed -n 's/^NULL9_PUBLIC_IP=//p' .env):${NULL9_HTTPS_PORT:-443}
from=$number
to=$new
moved=$(in_spares -c "SELECT string_agg(number::text, ' ' ORDER BY number) FROM machines WHERE (moved OR number = $number) AND number <> $new")
EOF_NOTE
    shared_files > move/packing/files
    # Those that came or went since then.
    awk 'FILENAME == ARGV[1] { now[$0]; next } $3 in now' move/packing/files move/packing/early-sums > move/packing/sums
    awk 'FILENAME == ARGV[1] { done[$3]; next } !($0 in done)' move/packing/sums move/packing/files > move/packing/late
    sums_of move/packing/late >> move/packing/sums
    parts=
    for part in note record spare-key $(sh spare-parts.sh moved-keys) settings.env database; do
        case " $parts " in *" $part "*) continue ;; esac
        [ -s "move/packing/$part" ] || continue
        parts="$parts $part"
        echo "$part" > move/packing/late
        (cd move/packing && sums_of late) >> move/packing/sums
    done
    [ "$(wc -l < move/packing/sums)" = $(($(wc -l < move/packing/files) + $(echo "$parts" | wc -w))) ] ||
        fail "some shared files could not be read"

    final=$folder/null9-move-$(date -u +%Y%m%dT%H%M%SZ).age
    [ ! -e "$final" ] || fail "there is a file $final already"
    echo "$final.part" > move/packing/part
    # shellcheck disable=SC2086 # One word for each.
    {
        tar -cf - --hard-dereference --owner 0 --group 0 -C "$here/move/packing" $parts \
            -C "$here" --verbatim-files-from -T move/packing/files -C "$here/move/packing" sums 2> move/packing/log ||
            echo failed > move/packing/failed
    } | "$age" -r "$recipient" -o "$final.part" || fail "the file could not be written"
    if [ -e move/packing/failed ]; then
        # Without the lines themselves, which could hold the name of a file.
        fail "not everything could be read, so the file is not complete"
    fi
    sync "$final.part" 2> /dev/null || sync
    sync

    # From here on, the server here is not in charge any more.
    in_server keep-record < move/packing/record 2> spare/log || { cat spare/log >&2; fail "the record could not be kept"; }
    trap - EXIT
    finish_pack
}
# Sum, size and name of each file in a list.
sums_of() {
    while IFS= read -r path; do
        sum=$(sha256sum < "$path") && echo "${sum%% *} $(stat -c %s "$path") $path"
    done < "$1"
}

# The file gets its name only after the server here has said that it is off, by exactly this
# record.
finish_pack() {
    trap go_back EXIT
    trap 'exit 1' INT TERM HUP
    was_helping=false
    final=$(cat move/packing/part)
    final=${final%.part}
    [ -e "$final.part" ] || [ -e "$final" ] || fail "the file $final.part is gone"
    start database server caddy || fail "the server did not start"
    wait_until 90 closed || fail "the server here does not say that it is off. It says: ${state:-nothing}"
    [ "$said_record" = "$(head -n 1 spare/takeover/record)" ] || fail "the server here is off, but for another reason"
    [ ! -e move/packing/record ] || [ "$said_record" = "$(cat move/packing/record)" ] || fail "the server here is off, but for another reason"
    [ ! -e "$final.part" ] || mv "$final.part" "$final"
    # Whoever used sudo also has to carry it.
    [ -z "${SUDO_UID:-}" ] || chown "$SUDO_UID" "$final" 2> /dev/null || true
    sync
    trap - EXIT INT TERM HUP
    shown=$(check_of "$final")
    rm -rf move/packing
    echo
    echo "The server is off here now, and says that it moved. It is locked in this file:"
    echo
    echo "    $final"
    echo
    echo "Carry it to the new machine, and run ./move.sh open <file> there. It asks for this check:"
    echo
    echo "    $shown"
    echo
    echo "If you change your mind before that: $0 undo"
}

undo() {
    has_moved || fail "this server didn't move, or it is on again already. See: $0 status"
    start database server || fail "the server did not start"
    wait_until 90 closed in_charge || fail "the server does not answer. See: docker compose logs server"
    if [ "$state" = closed ]; then
        said=$(dc exec -T server /null9-server who-answers < /dev/null) || fail "the server's address could not be asked"
        [ "$said" = nobody ] || fail "the new server answers at $(domain), so this one stays off"
        echo "The new server doesn't answer. Was its door ever open? If it was, everything since then gets"
        echo "lost: messages, and also bans, removed roles and changed passwords."
        printf 'Type never if it was never open, or lost to go back all the same: '
        IFS= read -r typed || typed=
        case $typed in
            never) dc exec -T server /null9-server take-back < /dev/null || exit 1 ;;
            lost) dc exec -T server /null9-server take-back --new-was-opened < /dev/null || exit 1 ;;
            *) fail "nothing was changed" ;;
        esac
        wait_until 300 in_charge || fail "the server here did not open its door. It says: ${state:-nothing}"
    fi
    start || fail "not everything started"
    helpers=$(helper)
    # shellcheck disable=SC2086 # One word for each.
    [ -z "$helpers" ] || docker start $helpers > /dev/null || true
    [ ! -s move/packing/part ] || rm -f "$(cat move/packing/part)"
    rm -rf move/packing
    echo "The server is on again here. The file is worthless now, so delete it. If the new machine has"
    echo "begun to open it, run ./move.sh cancel there."
}

# All of this server, also the programs of game-servers.sh, which are a project of their own.
containers() {
    docker ps -aq --filter "label=com.docker.compose.project=$project"
    docker ps -aq --filter "label=com.docker.compose.project=$project-game-servers"
}

erase() {
    if [ ! -e move/erasing ]; then
        has_moved || fail "this server didn't move, so it is not erased"
        said=$(in_server who-answers < /dev/null 2> spare/log) || { cat spare/log >&2; fail "the server's address could not be asked"; }
        [ "$said" = on ] || fail "the new server doesn't answer at $(domain), so nothing is erased. This may be all that
is left of your server"
        echo "This deletes the whole server on this machine: the database, shared files, keys, settings"
        echo "and nightly backups. The new server runs, and is not touched."
        printf 'Type the name of this server to go on: '
        IFS= read -r typed || typed=
        [ "$typed" = "$(domain)" ] || fail "that is not its name. Nothing was changed"
        mkdir -p move
        sed -n "s/^NULL9_BACKUP_COPY=//p" .env | tr -d "'" > move/erasing
        sync
    fi
    copy=$(cat move/erasing)
    # By their labels, because Docker Compose needs settings that may be gone already.
    helpers=$(helper)
    # shellcheck disable=SC2046,SC2086 # One word for each.
    docker rm -f -v $helpers $(containers) > /dev/null 2>&1 || true
    COMPOSE_PROJECT_NAME=$project ./try-update.sh clear
    docker volume ls -q --filter "label=com.docker.compose.project=$project" | xargs -r docker volume rm > /dev/null
    docker network ls -q --filter "label=com.docker.compose.project=$project" | xargs -r docker network rm > /dev/null 2>&1 || true
    docker network ls -q --filter "label=com.docker.compose.project=$project-game-servers" | xargs -r docker network rm > /dev/null 2>&1 || true
    [ -z "$(containers)$(docker volume ls -q --filter "label=com.docker.compose.project=$project")" ] ||
        fail "some containers or volumes are still there. Run this again"
    # The record goes last, when there is nothing left that it could keep off.
    rm -rf files nightly backups update games game-servers.conf secrets settings.env settings.env.before-move .env spare
    rm -rf move move-request
    sync
    echo "The server is erased here. This could not reach:"
    [ -z "$copy" ] || echo "- the second folder of the nightly backups: $copy"
    echo "- copies that you made by hand, of backups, keys or the locked file"
    echo "- copies of this disk, such as snapshots. Never start one: it doesn't know of the move"
    for own in compose.override.yaml compose.override.yml; do
        [ ! -f "$own" ] || echo "- your own $own"
    done
    echo "If you give this machine away, erase the whole disk."
}

# --- The new machine ---

# The server must never be mixed with another one.
must_be_empty() {
    if [ -s spare/takeover/record ] || [ -n "$number" ]; then
        fail "this machine has a server already, or had one. Use one where Null9 is new"
    fi
    [ -z "$(find files -type f 2> /dev/null | head -n 1)" ] || fail "there are shared files here already. Use a machine where Null9 is new"
    if docker volume inspect "${project}_database" > /dev/null 2>&1; then
        start --wait database || fail "the database did not start"
        people=$(postgres -d null9 -c "SELECT to_regclass('users') IS NOT NULL" < /dev/null)
        [ "$people" = f ] || people=$(postgres -d null9 -c "SELECT count(*) FROM users" < /dev/null)
        case $people in f | 0) ;; *) fail "there are accounts here already. Use a machine where Null9 is new" ;; esac
    fi
    docker image inspect "$project-server" > /dev/null 2>&1 || fail "there is no Null9 on this machine yet. Run this first: docker compose build server"
}

receive() {
    [ ! -e move/placing ] || fail "a server is being put in place here already. Go on with: $0 open"
    must_be_empty
    get_age
    if [ ! -s move/key ]; then
        "$age-keygen" -pq -o move/new-key 2> /dev/null || fail "the key could not be made"
        mv move/new-key move/key
    fi
    {
        echo null9-move-request-1
        echo "key=$("$age-keygen" -y move/key)"
        echo "domain=$(domain)"
        echo "migration=$(newest_migration)"
    } > move/request
    cat move/request > move-request
    # Nothing in it is secret, and someone has to carry it.
    chmod 644 move-request
    echo "Carry this file to the old machine:"
    echo
    echo "    $here/move-request"
    echo
    echo "Then run ./move.sh pack <that file> <a folder with room> there. It asks for this check:"
    echo
    echo "    $(check_of move-request)"
}

# Prints the unlocked file. What it says about a failure would be about the key.
unlock() { "$age" -d -i move/key "$file" 2> move/log; }
# Gives all of it to a command, and fails if either does. If only the empty end of the archive is
# missing, tar doesn't notice, but age does.
unlock_for() {
    rm -f move/cut-off
    { unlock || touch move/cut-off; } | {
        result=0
        "$@" || result=$?
        cat > /dev/null
        exit "$result"
    } && [ ! -e move/cut-off ]
}

open() {
    if [ ! -e move/placed ]; then
        [ -s move/key ] || fail "this machine has no key for a server. Start with: $0 receive"
        [ -n "$file" ] || fail "add the file from the old machine"
        get_age
        [ -e move/placing ] || must_be_empty
        unpack
        place
    fi
    bring_up
}

unpack() {
    has_check "$file" || fail "that is another check, so this may be another file, or not all of it. Nothing was unlocked"
    rm -rf move/look move/unpacked
    mkdir -p move/look/takeover move/unpacked
    unlock | tar -xf - -C move/look --no-same-owner --no-same-permissions --occurrence=1 note record spare-key 2> /dev/null || true
    note=move/look/note
    if [ ! -f "$note" ] || [ -L "$note" ] || [ "$(head -n 1 "$note")" != null9-move-1 ]; then
        fail "this machine has no key for that file, or it is not one that this version knows"
    fi
    group=$(field "$note" group) packed=$(field "$note" packed) hours=$(field "$note" hours) from=$(field "$note" from)
    look_number=$(field "$note" to) moved=$(field "$note" moved) name=$(field "$note" domain) at=$(field "$note" address)
    migration=$(field "$note" migration) database=$(field "$note" database)
    printf %s "$group" | grep -Eqx '[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}' || fail "the note in the file is not one that Null9 made"
    printf %s "$at" | grep -Eqx '[0-9]{1,3}(\.[0-9]{1,3}){3}:[0-9]{1,5}' || fail "the note in the file is not one that Null9 made"
    for one in "$packed" "$hours" "$migration" "$database"; do is_whole "$one" || fail "the note in the file is not one that Null9 made"; done
    for one in "$from" "$look_number" $moved; do is_number "$one" || fail "the note in the file is not one that Null9 made"; done
    grep -Eqx '[0-9a-f]{64}' move/look/spare-key || fail "the key in the file is not one that Null9 made"
    [ "$name" = "$(domain)" ] || fail "the server in this file is $name. Run setup.sh with that name first"
    now=$(date +%s)
    [ "$hours" -le 168 ] || fail "the note in the file is not one that Null9 made"
    [ "$packed" -le $((now + 600)) ] || fail "the file was packed in the future. Set the clocks of both machines"
    [ "$now" -le $((packed + hours * 3600)) ] || fail "the file is too old. On the old machine, run ./move.sh undo, and pack it again"
    [ "$migration" -le "$(newest_migration)" ] || fail "the Null9 on this machine is older than the server in the file. Update it first"
    {
        printf '{"group" : "%s", "machines" : [{"number" : %s, "address" : "https://%s"}' "$group" "$look_number" "$name"
        for one in $moved; do printf ', {"number" : %s, "address" : "https://%s", "moved" : true}' "$one" "$name"; done
        echo ']}'
    } > move/look/machines.json
    give -R move/look
    arrive -e NULL9_SPARE_DIR=/look/takeover || fail "the record in the file does not fit"
    case $(in_look -e NULL9_SPARE_DIR=/look/takeover server who-answers < /dev/null 2> move/log) in
        on) fail "the old server was turned on again, so this file is worthless. Run: $0 cancel" ;;
        off) echo "The old server is off." ;;
        nobody) echo "The old server doesn't answer. Before the door opens here, this asks for what ./move.sh status shows there." ;;
        *) cat move/log >&2; fail "the old server could not be asked" ;;
    esac

    echo "Looking through the file."
    # Only plain files with a name that Null9 gives, before any of it is on the disk.
    unlock_for tar -tvf - --numeric-owner --quoting-style=escape > move/listing 2> /dev/null || fail "the file is damaged"
    keys=$(sh spare-parts.sh moved-keys | sed 's/\./\\./g; s/ /|/g')
    wrong=$(awk '{ print substr($1, 1, 1), NF, $6 }' move/listing |
        grep -Evcx -- "- 6 (note|record|sums|database|settings\.env|$keys|files/([0-9a-f]{2}|kept)/[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12})") || true
    [ "$wrong" = 0 ] || fail "there are things in the file that Null9 does not put there"
    [ -z "$(awk '{ print $6 }' move/listing | sort | uniq -d)" ] || fail "there are things in the file twice"
    # What is in it, and the database twice while it is put in place.
    need=$(awk -v database="$database" '{ sum += $3 } END { printf "%.0f", sum + 2 * database + 209715200 }' move/listing)
    left=$(free_in .)
    [ "$left" -gt "$need" ] || fail "this disk needs $(megabytes "$need") free, and has $(megabytes "$left")"
    echo "Unpacking $(megabytes "$need") at most."
    unlock_for tar -xf - -C move/unpacked --no-same-owner --no-same-permissions 2> move/log || fail "the file could not be unpacked"
    [ -z "$(find move/unpacked ! -type f ! -type d | head -n 1)" ] || fail "there are things in the file that Null9 does not put there"
    (cd move/unpacked && find . -type f ! -path ./sums | sed 's|^\./||' | LC_ALL=C sort) > move/found
    awk '{ print $3 }' move/unpacked/sums | LC_ALL=C sort | cmp -s - move/found || fail "the file is not complete"
    (cd move/unpacked && sums_of ../found) | LC_ALL=C sort > move/have
    LC_ALL=C sort move/unpacked/sums | cmp -s - move/have || fail "a part of the file is damaged"
    for part in record spare-key two-factor-key database; do
        [ -s "move/unpacked/$part" ] || fail "there is no $part in the file"
    done
    for key in $(sh spare-parts.sh moved-keys); do
        [ ! -e "move/unpacked/$key" ] || [ "$(wc -c < "move/unpacked/$key")" -le 1048576 ] || fail "the $key in the file is not one"
    done
}
# Keeps the record, and with it a lock on the door.
arrive() { in_look "$@" server arrive "$from" "https://$name" "$at" < move/look/record 2> move/log || { cat move/log >&2; return 1; }; }

# All of this can be done again after a power cut. Nothing of it opens the door.
place() {
    echo "Putting the server in place."
    touch move/placing
    sync
    dc --profile backups rm -sf server caddy livekit backup backup-check > /dev/null 2>&1
    make_folders
    arrive || fail "the record could not be kept"
    cat move/look/machines.json > spare/known/machines.json
    give spare/known/machines.json
    for key in $(sh spare-parts.sh moved-keys); do
        [ -s "move/unpacked/$key" ] || continue
        cat "move/unpacked/$key" > secrets/new-key
        give secrets/new-key
        mv secrets/new-key "secrets/$key"
    done

    start --wait database || fail "the database did not start"
    postgres -d postgres -c "DROP DATABASE IF EXISTS null9_restored" -c "CREATE DATABASE null9_restored OWNER null9" < /dev/null 2> move/log ||
        fail "the database could not be made"
    # Its messages could hold what people wrote.
    dc exec -T database pg_restore -U null9 -d null9_restored --exit-on-error < move/unpacked/database > /dev/null 2>&1 ||
        fail "the database in the file could not be put back"
    postgres -d postgres -c "DROP DATABASE IF EXISTS null9_replaced" \
        -c "BEGIN; ALTER DATABASE null9 RENAME TO null9_replaced; ALTER DATABASE null9_restored RENAME TO null9; COMMIT" \
        -c "DROP DATABASE null9_replaced" < /dev/null 2> move/log || fail "the database could not be put in place"
    number=
    make_list
    highest=$look_number
    for one in $moved; do [ "$one" -le "$highest" ] || highest=$one; done
    in_spares -c "UPDATE sign_of_life SET group_id = '$group'" -c "DELETE FROM machines" \
        -c "INSERT INTO machines (number, address, name, pin) VALUES ($look_number, '', '$name', '')" \
        -c "SELECT setval('numbers', $highest)" > /dev/null
    for one in $moved; do
        in_spares -c "INSERT INTO machines (number, address, name, pin, removed_at, moved) VALUES ($one, '', '$name', '', now(), true)"
    done

    if [ -d move/unpacked/files ]; then
        (cd move/unpacked && find files -mindepth 1 -maxdepth 1 -type d) | while IFS= read -r one; do
            mkdir -p "$one"
            find "move/unpacked/$one" -type f -exec mv -t "$one" {} +
        done
    fi
    give -R files
    if [ ! -e move/settings-kept ]; then
        [ ! -s settings.env ] || mv settings.env settings.env.before-move
        touch move/settings-kept
    fi
    [ ! -s move/unpacked/settings.env ] || cat move/unpacked/settings.env > settings.env
    # Without the number, the server would not start with the record that lies there.
    number=$look_number
    write_settings "" "" ""
    touch move/placed
    sync
    rm -rf move/unpacked move/listing move/found move/have
}

bring_up() {
    if [ -e move/opened ]; then
        finish_open
        return 0
    fi
    start database livekit server || fail "the server did not start"
    echo "Starting it, with the door still shut."
    wait_until 900 held in_charge closed || fail "the server is not ready yet. See: docker compose logs server. Then go on with: $0 open"
    [ "$state" != closed ] || fail "the old server was turned on again, so the file is worthless. Run: $0 cancel"
    if [ "$state" = held ]; then
        echo "Everything is in place. From now on, the old server can't be turned on again without losing"
        echo "what is written here. Open?"
        is_yes || fail "the door stays shut. Go on with: $0 open. Or give up: $0 cancel"
        # Asks the old server once more by itself.
        set --
        if [ "$(dc exec -T server /null9-server who-answers < /dev/null 2> /dev/null)" = nobody ]; then
            echo "The old server doesn't answer, so this can't know whether it is off. Run ./move.sh status there,"
            echo "and type the word that it shows. If that machine is broken or doesn't exist any more, type gone."
            printf 'The word: '
            IFS= read -r typed || typed=
            set -- --word "$typed"
            if [ "$typed" = gone ]; then
                echo "If it does run, there are two servers until an app or the two machines notice, and what was"
                echo "written on one of them is lost."
                is_yes || fail "the door stays shut. Go on with: $0 open"
                set -- --old-is-gone
            fi
        fi
        dc exec -T server /null9-server open-door "$@" < /dev/null || fail "go on with: $0 open. Or give up: $0 cancel"
        wait_until 60 in_charge || fail "the door is still shut. The server says: ${state:-nothing}"
    fi
    touch move/opened
    finish_open
}

finish_open() {
    # The key goes first: nobody can open the file after this.
    rm -f move/key move/new-key
    sync
    start || fail "the server runs, but not everything started. Go on with: $0 open"
    rm -rf move-request move
    echo "The server moved here, and is open. Left for you:"
    echo "- Let the name $(domain) lead to this machine, if it doesn't yet."
    echo "- Delete the locked file. Nobody can open it any more."
    echo "- Nightly backups, if you want them: ./backups.sh on. They start anew here."
    echo "- Updating from the app, if you want it: ./app-updates.sh on"
    echo "- After a week, run ./move.sh erase on the old machine. Everything is still there."
}

cancel() {
    [ ! -e move/packing ] || fail "this is the old machine. To turn the server on again here: $0 undo"
    if [ -e move/opened ] || { [ -s spare/takeover/record ] && ! grep -qs '"until":null' spare/takeover/old-machine; }; then
        fail "the server is open here, so there is nothing to cancel"
    fi
    if [ -e move/placing ]; then
        echo "This deletes the server that was put in place here. The one on the old machine is not touched."
        is_yes || fail "nothing was changed"
        dc --profile backups rm -sf server caddy livekit database backup backup-check > /dev/null 2>&1 || true
        for volume in database database-socket; do
            ! docker volume inspect "${project}_$volume" > /dev/null 2>&1 || docker volume rm "${project}_$volume" > /dev/null
        done
        rm -rf files
        for key in $(sh spare-parts.sh moved-keys); do rm -f "secrets/$key"; done
        rm -f settings.env
        [ ! -e settings.env.before-move ] || mv settings.env.before-move settings.env
        rm -f spare/settings
        number=
        apply_settings
        rm -rf spare
        # What setup.sh made here, so that the machine can receive again.
        mkdir -p files
        give files
        new_key two-factor-key
        for key in login-client-secret login-ca.pem ai-key; do
            : > "secrets/$key"
            give "secrets/$key"
        done
        make_folders
    fi
    rm -rf move move-request
    sync
    echo "The key is gone, so nobody can open the file any more. Delete it too."
}

status() {
    if [ -e move/erasing ]; then
        echo "The server here is half erased. Go on with: $0 erase"
        return 0
    fi
    if [ -e move/placed ] || [ -e move/placing ]; then
        echo "A server is moving to this machine. Its door is shut. Go on with: $0 open"
        return 0
    fi
    [ ! -s move/key ] || echo "This machine has a key, and waits for a file. Open it with: $0 open <file>"
    ask_standing
    if has_moved; then
        if [ -z "$state" ] && start database server; then wait_until 90 closed || true; fi
        [ "$state" = closed ] || fail "this server moved, but it does not say that it is off. It says: ${state:-nothing}"
        echo "This server moved to another machine, and is OFF here. The word for that:"
        echo
        echo "    $word"
        echo
        [ ! -s move/packing/part ] || echo "There is no finished file yet. Go on with: $0 pack"
        return 0
    fi
    case $state in
        in_charge) echo "This server is ON, and serves everyone." ;;
        '') echo "The server does not run, or never had another machine. Start it with: docker compose up -d" ;;
        *) echo "This server says: $state" ;;
    esac
    [ "$word" = - ] || [ -z "$word" ] || echo "The word for that: $word"
}

if [ "$command" != status ]; then
    mkdir -p spare
    exec 9< spare
    flock -n 9 || fail "move.sh or spare.sh is already running"
    if [ -d files ]; then
        exec 8< files
        flock -n 8 || fail "a backup, restore.sh or clear-files.sh is running. Try again in a few minutes"
    fi
fi
"$command"
