#!/bin/sh
# Installs the newest signed version of the server when the server asks for that. It runs in
# a container with Docker's socket, so it has full control of the machine. Keep it short.
#
# The server can only say "now": this never reads what it wrote, and never takes a version,
# an address or a command from it. See docs/decisions/0012.
set -u
umask 077

keys=/keys
dir=${NULL9_DIR:?}
request=$dir/update/request
status=$dir/update/status
work=$dir/update/work
image=${COMPOSE_PROJECT_NAME:?}-server
api="https://api.github.com/repos/Sinoffate/null9/releases?per_page=100"
downloads=https://github.com/Sinoffate/null9/releases/download
if [ -n "${NULL9_TEST_SOURCE:-}" ]; then
    api=$NULL9_TEST_SOURCE/releases downloads=$NULL9_TEST_SOURCE/download
fi
# Seconds between two updates that stopped the server.
pause=${NULL9_TEST_PAUSE:-600}
list=null9-update.json
archive=null9-server-linux-x64.tar.gz
most=1073741824
version=
problem=
# How many seconds the database took to change on the copy.
took=
# The version that was not tried because there was no space for a copy of the database.
untried=

# What the app shows. Only fixed words, versions and times.
tell() {
    jq -n --arg channel "$NULL9_CHANNEL" --arg state "$1" --arg detail "${2:-}" --arg version "$version" \
        --arg took "$took" \
        '{channel: $channel, state: $state, detail: $detail, version: $version, at: (now | floor)}
            + if $took == "" then {} else {change_seconds: ($took | tonumber)} end' \
        > "$status/new"
    chmod 644 "$status/new"
    mv "$status/new" "$status/status.json"
    log "$1 ${2:-} $version"
}

log() { echo "$(date -u +%FT%TZ) $*" >&2; }
clear_work() { rm -rf "${work:?}"; }
# Without -f, because only then the owner's compose.override.yaml counts too.
compose() { docker compose --project-directory "$dir" "$@"; }
in_database() { compose exec -T database "$@"; }
setting() { sed -n "s/^$1=//p" "$dir/.env" | tail -n 1; }
label() { docker inspect --format '{{index .Config.Labels "org.opencontainers.image.version"}}' "$1"; }
# Docker's time in seconds since 1970. It can be in the machine's own time zone, such as
# 2026-12-30T01:48:00.51-08:00.
seconds() {
    jq -ern --arg time "$1" '$time
        | capture("^(?<date>[0-9-]+T[0-9:]+)([.][0-9]+)?(Z|(?<sign>[+-])(?<h>[0-9]{2}):(?<m>[0-9]{2}))$")
        | (.date + "Z" | fromdateiso8601)
            - (if .sign then (.sign + "1" | tonumber) * ((.h | tonumber) * 3600 + (.m | tonumber) * 60) else 0 end)'
}
postgres_version() { sed -n 's/^ *image: postgres:\([0-9]*\).*/\1/p' "$1/compose.yaml"; }

# Address, file and the most bytes. What arrives counts for nothing until it is checked.
get() {
    for _ in 1 2 3; do
        # shellcheck disable=SC3040 # This container's shell has it.
        if (set -o pipefail; wget -q -T 60 -O - "$1" | head -c "$3" > "$2"); then return 0; fi
    done
    return 1
}

# The tags of the versions above $1, newest first. All of them, if that is empty.
newer() {
    jq -r --arg channel "$NULL9_CHANNEL" --arg now "$1" '
        def number: "(0|[1-9][0-9]{0,4})";
        def key:
            capture("^(?<a>\(number))\\.(?<b>\(number))\\.(?<c>\(number))(-test\\.(?<t>[1-9][0-9]{0,4}))?$")
            # A test version comes before the stable one that it leads to.
            | [(.a, .b, .c | tonumber), (if .t then 0 else 1 end), (.t // "0" | tonumber)];
        ($now | if . == "" then null else [key][0] // error("not a version") end) as $floor
        | [.[] | select(.draft == false) | .prerelease as $is_test | .tag_name | strings
            | select(contains("-") == $is_test and ($channel == "test" or ($is_test | not)))
            | {tag: ., key: key}
            | select($floor == null or .key > $floor)]
        | sort_by(.key) | reverse | .[:10][].tag'
}

# Whether the list of version $1 is signed with a key that counts for that kind of version.
is_signed() {
    case $1 in
        *-test.*) trusted="test" ;;
        *) trusted="main backup" ;;
    esac
    # Only the kind of signature that the app takes too.
    [ "$(sed -n 2p "$work/$list.minisig" | base64 -d 2> /dev/null | head -c 2)" = ED ] || return 1
    for key in $trusted; do
        if [ -s "$keys/$key.pub" ] &&
            minisign -V -q -H -p "$keys/$key.pub" -m "$work/$list" -x "$work/$list.minisig" 2> /dev/null; then
            return 0
        fi
    done
    return 1
}

# Finds and unpacks a version. Everything here happens while the server runs.
fetch() {
    problem=machine
    [ "$(uname -m)" = x86_64 ] || return 1
    problem=failed
    now=$(label "$1") || return 1
    made=$(seconds "$(docker inspect --format '{{.Created}}' "$1")") || return 1
    problem=download
    get "$api" "$work/releases" 20000000 || return 1
    tags=$(newer "$now" < "$work/releases") || return 1
    problem=nothing-newer
    [ -n "$tags" ] || return 1
    problem=not-trusted
    for tag in $tags; do
        get "$downloads/$tag/$list" "$work/$list" 100000 || continue
        get "$downloads/$tag/$list.minisig" "$work/$list.minisig" 10000 || continue
        is_signed "$tag" || { log "no signature that counts for $tag"; continue; }
        # The version is in the signed list, so an old list can't pass for a new version.
        file=$(jq -er --arg tag "$tag" --arg name "$archive" --argjson most "$most" '
            select(.format == 1 and .version == $tag) | .files[]
            | select(.system == "server-linux-x64" and .name == $name)
            | select((.size | type) == "number" and .size > 0 and .size <= $most)
            | select(.sha256 | test("^[0-9a-f]{64}$")) | "\(.size) \(.sha256)"' "$work/$list") || continue
        version=$tag
        break
    done
    [ -n "$version" ] || return 1

    tell working downloading
    size=${file% *}
    problem=database
    data=$(in_database psql -qAtU null9 -d null9 -c "SELECT pg_database_size('null9')" < /dev/null) || return 1
    problem=space
    # In kilobytes: the archive, what is in it, and two copies of the database.
    free=$(df -Pk "$dir" | awk 'NR == 2 { print $4 }')
    [ "$free" -gt $(((size * 6 + data * 2) / 1024 + 500000)) ] || return 1
    problem=download
    get "$downloads/$version/$archive" "$work/$archive" "$size" || return 1
    problem=not-trusted
    echo "${file#* }  $work/$archive" | sha256sum -c -s || return 1

    # From here on, the content is what we signed.
    problem=failed
    mkdir "$work/new" && tar -xzf "$work/$archive" -C "$work/new" --strip-components 1 --no-same-owner || return 1
    # A server that was built by hand has no version to compare, only its date.
    problem=nothing-newer
    if [ -z "$now" ] && [ "$(cat "$work/new/made")" -le "$made" ]; then return 1; fi
    problem=database-version
    [ "$(postgres_version "$work/new/deploy")" = "$(postgres_version "$dir")" ] || return 1
    problem=failed
    docker load -q -i "$work/new/image.tar" >&2 || return 1
    [ "$(label "null9-server:$version")" = "$version" ] || return 1
    problem=download
    set -- "$work/new/deploy/compose.yaml"
    # What a server with spares runs besides. See spare.sh.
    ! grep -qs "^NULL9_MACHINE_ADDRESS=" "$dir/spare/settings" || set -- "$@" "$work/new/deploy/compose.spare.yaml"
    sed -n 's/^ *image: \([^ ]*@sha256:[0-9a-f]*\)$/\1/p' "$@" | sort -u > "$work/images"
    while read -r other; do
        docker image inspect "$other" > /dev/null 2>&1 || docker pull -q "$other" < /dev/null >&2 || return 1
    done < "$work/images"
}

# Starts the version on a copy of the database, while the real server runs. Nothing it could
# reach there is real.
try_out() {
    tell working checking
    problem=failed
    took=$(NULL9_DIR=$dir /bin/sh /try-update.sh for-helper "null9-server:$version" "$work/new/deploy/compose.yaml")
    case $? in
        0) return 0 ;;
        3) problem=check-failed ;;
        4)
            problem=check-space
            # Whoever pressed again after reading that wants it without the check.
            if [ "$untried" = "$version" ]; then
                log "going on without trying $version"
                return 0
            fi
            ;;
    esac
    docker image rm "null9-server:$version" > /dev/null 2>&1
    took=
    return 1
}

# Runs the setup.sh that is in the folder now, with the answers from before. It gets a
# container of its own, without Docker's socket.
set_up() {
    user=$(setting NULL9_USER)
    # Where root ran it before, it gives the files to the servers' own user.
    [ "$user" != 65532:65532 ] || user=0:0
    set -- "$(setting NULL9_DOMAIN)" "$(setting NULL9_PUBLIC_IP)"
    port=$(setting NULL9_SITE)
    case $port in http://:*) set -- --proxy-port "${port#http://:}" "$@" ;; esac
    docker run --rm --network host --read-only --tmpfs /tmp --cap-drop ALL --cap-add CHOWN \
        --cap-add DAC_OVERRIDE --cap-add FOWNER --security-opt no-new-privileges --user "$user" \
        -v "$dir:$dir" -w "$dir" --entrypoint /bin/sh "$own_image" ./setup.sh "$@" \
        < /dev/null > /dev/null
}

# Changing a large database can take a while, so this waits up to ten minutes. A server that
# keeps failing is given up on sooner.
is_well() {
    tries=0
    while [ "$tries" -lt 200 ]; do
        tries=$((tries + 1))
        # shellcheck disable=SC2046 # One id for each.
        restarts=$(docker inspect --format '{{.RestartCount}}' $(compose ps -aq server livekit database) | sort -n | tail -n 1)
        [ "${restarts:-9}" -lt 3 ] || return 1
        if answers; then
            sleep 5
            if answers; then return 0; fi
        fi
        sleep 3
    done
    return 1
}
answers() {
    compose exec -T server /null9-server healthcheck < /dev/null 2> /dev/null &&
        wget -q -T 3 -O /dev/null http://127.0.0.1:7880/
}
# An update that was cut short can leave a second container of the same part. Docker Compose
# then tidies up but starts nothing, so this removes them first. The data is not in them.
start() {
    compose rm -s -f "$@" >&2 && compose up -d --no-build --no-deps "$@" >&2
}
start_database() {
    start database || return 1
    for _ in $(seq 120); do
        if in_database pg_isready -q -U null9 -d null9 < /dev/null 2> /dev/null; then return 0; fi
        sleep 1
    done
    return 1
}
start_all_but_proxy() { start_database && start livekit server; }
# The tunnel for spares, if there are any. The server is well without it.
start_spare_parts() {
    parts=$(compose config --services | grep '^spare-')
    # shellcheck disable=SC2086 # One word for each.
    [ -z "$parts" ] || start $parts || log "the parts for spares did not start"
}
# The parts that backups.sh turned on, if it did. A backup must not be in the way of an update.
backups() { compose config --services 2> /dev/null | grep -Ex 'backup|backup-check'; }
# shellcheck disable=SC2046 # One name for each.
stop_all_but_database() { compose stop caddy livekit server $(backups) >&2; }
# The server is well without them, so this never makes an update fail.
start_backups() {
    for part in $(backups); do start "$part" || log "cannot start $part"; done
}

# Remembers how far an update got, also when the machine stops. No file means that none is
# on its way.
phase() { echo "$1" > "$work/phase.new" && sync && mv "$work/phase.new" "$work/phase" && sync; }

install() {
    problem=failed
    tell working stopping
    phase stopped && stop_all_but_database || return 1

    tell working backing-up
    # For going back. Nobody can write in between, so private messages stay as they are.
    in_database pg_dump -U null9 -Fc --exclude-table-data=call_groups null9 \
        < /dev/null > "$work/database" || return 1
    [ -s "$work/database" ] || return 1
    mkdir -p "$dir/backups" && chmod 700 "$dir/backups" || return 1
    # For restoring later. By then the apps are further on, and need new groups.
    in_database pg_dump -U null9 -Fc --exclude-table-data=call_groups \
        --exclude-table-data='direct_*' null9 < /dev/null > "$work/backup" || return 1
    [ -s "$work/backup" ] || return 1
    mv "$work/backup" "$dir/backups/before-$version.backup" || return 1
    # The newest three stay. Only our own names are in there.
    # shellcheck disable=SC2012
    ls -t "$dir"/backups/before-*.backup | tail -n +4 | while read -r old; do rm -f "${old:?}"; done
    # What the next steps change. The names come from the archive that we signed.
    (cd "$work/new/deploy" && ls) > "$work/names" || return 1
    (cd "$dir" && for name in $(cat "$work/names") .env settings.env secrets; do
        if [ -e "$name" ]; then echo "$name"; fi
    done > "$work/before" && tar -cf "$work/before.tar" -T "$work/before") || return 1

    phase changing || return 1
    tell working installing
    owner=$(stat -c %u:%g "$dir/compose.yaml") || return 1
    while read -r name; do
        # The owner's own, and what turns this helper on.
        case $name in settings.env | compose.override.* | app-updates.sh) continue ;; esac
        [ -f "$work/new/deploy/$name" ] || continue
        mode=644
        [ ! -x "$work/new/deploy/$name" ] || mode=755
        cp "$work/new/deploy/$name" "$work/file" && chown "$owner" "$work/file" &&
            chmod "$mode" "$work/file" && mv "$work/file" "$dir/$name" || return 1
    done < "$work/names"
    set_up || return 1
    docker tag "null9-server:$version" "$image:latest" || return 1

    tell working starting
    problem=did-not-start
    start_all_but_proxy && is_well || return 1
    compose run --rm --no-deps -T caddy caddy validate --config /etc/caddy/Caddyfile < /dev/null > /dev/null 2>&1 || return 1

    # From here on people can write to it, so there is no way back.
    phase open || return 1
    finish
}

finish() {
    start_backups
    if start caddy; then
        start_spare_parts
        clear_work
        docker image rm "null9-server:$version" > /dev/null 2>&1
        tell "done"
    else
        clear_work
        tell failed proxy
    fi
}

# Puts back what was there. Nobody could reach the server in between, so nothing gets lost.
undo() {
    tell working going-back
    # Going back removes the containers of the new version, and their logs with them.
    log "the last lines of what did not work:"
    compose logs --no-color --tail 40 server livekit database >&2
    stop_all_but_database
    if [ "$(cat "$work/phase")" != stopped ]; then
        tar -xf "$work/before.tar" -C "$dir" || return 1
        docker tag "$image:before" "$image:latest" || return 1
        start_database || return 1
        in_database psql -qU postgres -v ON_ERROR_STOP=1 \
            -c "DROP DATABASE IF EXISTS null9_restored" \
            -c "CREATE DATABASE null9_restored OWNER null9" < /dev/null >&2 || return 1
        in_database pg_restore -U null9 -d null9_restored --exit-on-error < "$work/database" >&2 || return 1
        in_database psql -qU postgres -v ON_ERROR_STOP=1 \
            -c "DROP DATABASE IF EXISTS null9_replaced" \
            -c "BEGIN; ALTER DATABASE null9 RENAME TO null9_replaced; ALTER DATABASE null9_restored RENAME TO null9; COMMIT" \
            < /dev/null >&2 || return 1
    fi
    start_all_but_proxy && is_well || return 1
    phase undone && start caddy || return 1
    start_spare_parts
    start_backups
    in_database psql -qU postgres -c "DROP DATABASE IF EXISTS null9_replaced" < /dev/null >&2
    return 0
}

undo_or_say() {
    if undo; then
        clear_work
        tell failed "$1"
    else
        # What it takes to repair this by hand stays in update/work.
        tell failed stuck
    fi
}

update() {
    version='' took=''
    untried=$(jq -r 'select(.state == "failed" and .detail == "check-space") | .version' "$status/status.json" 2> /dev/null)
    tell working looking
    clear_work
    if mkdir "$work" && running=$(compose ps -aq server) && [ -n "$running" ] &&
        old=$(docker inspect --format '{{.Image}}' "$running") && docker tag "$old" "$image:before" &&
        fetch "$old" && try_out; then
        install || undo_or_say "$problem"
        last=$(date +%s)
    else
        # A try is a lot of work too, and the next one would end the same.
        [ "$problem" != check-failed ] || last=$(date +%s)
        clear_work
        tell failed "${problem:-failed}"
    fi
    problem=
}

# The image that this container runs, whatever its name points to later.
own=$(sed -n 's|.*/containers/\([0-9a-f]\{64\}\)/.*|\1|p' /proc/self/mountinfo | head -n 1)
if [ -z "$own" ] || ! own_image=$(docker inspect --format '{{.Image}}' "$own"); then
    log "cannot find this container's own image"
    sleep 60
    exit 1
fi

mkdir -p "$status" && chmod 755 "$dir/update" "$status"
(while :; do touch "$status/alive"; sleep 5; done) &
beat=$!
trap 'kill "$beat"; exit 0' TERM INT

# A copy of the database from a check that was cut short.
NULL9_DIR=$dir /bin/sh /try-update.sh clear
# A press from while this was off counts for nothing.
rm -rf "${request:?}/now"
last=0
state=$(jq -r '"\(.state) \(.channel)"' "$status/status.json" 2> /dev/null)
if [ -e "$work/phase" ]; then
    version=$(jq -r '.version | strings' "$status/status.json" 2> /dev/null)
    case $(cat "$work/phase") in
        open) finish ;;
        undone)
            start caddy
            start_backups
            clear_work
            tell failed interrupted
            ;;
        *) undo_or_say interrupted ;;
    esac
elif [ "$state" != "done $NULL9_CHANNEL" ] && [ "$state" != "failed $NULL9_CHANNEL" ]; then
    tell idle
fi

while :; do
    # This follows no links, and only looks whether something has that name.
    if [ -n "$(find "$request" -maxdepth 1 -name now)" ]; then
        rm -rf "${request:?}/now"
        if [ -e "$work/phase" ]; then
            tell failed stuck
        elif [ $(($(date +%s) - last)) -lt "$pause" ]; then
            tell failed too-soon
        else
            update
        fi
    fi
    sleep 2
done
