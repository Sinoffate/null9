#!/bin/sh
# What runs inside the containers of compose.spare-main.yaml and compose.spare-copy.yaml, one part in each.
# spare.sh is the command for people. See docs/spare-server.md.
# shellcheck disable=SC3045 # The containers' shell has "read -t".
set -eu
umask 077
trap 'exit 0' TERM INT

log() { echo "$*" >&2; }
# So that a stop does not have to wait for the end of a pause.
pause() { sleep "$1" & wait $! || true; }

# Whether an address is only for a private network. 100.64.0.0/10 is Tailscale's, but some
# internet providers use it too, so there the name of the interface has to match.
is_private() {
    echo "$1" | awk -F. '
        !/^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/ { exit 1 }
        { for (i = 1; i <= 4; i++) if ($i > 255 || $i ~ /^0./) exit 1 }
        $1 == 10 || ($1 == 192 && $2 == 168) || ($1 == 172 && $2 >= 16 && $2 <= 31) { exit 0 }
        $1 == 100 && $2 >= 64 && $2 <= 127 { exit 0 }
        { exit 1 }'
}
# The interface that has the address. Fails if this machine doesn't have it.
interface_of() {
    ip -4 -o addr | awk -v address="$1" '
        { sub("/.*", "", $4); sub("@.*", "", $2) }
        $4 == address { print $2; found = 1; exit }
        END { exit !found }'
}
may_listen() {
    is_private "$1" || { log "Error: $1 is not a private address."; return 1; }
    name=$(interface_of "$1") || { log "Error: this machine doesn't have the address $1."; return 1; }
    case $1:$name in
        100.*:tailscale*) ;;
        100.*) log "Error: $1 is not from Tailscale here, so your internet provider may use it."; return 1 ;;
    esac
}

# One key for each file in that folder. Without any, nobody may come in.
allowed() {
    for pin in "$1"/*; do
        [ ! -s "$pin" ] || printf ' --allow-spki-pin sha256:%s' "$(cat "$pin")"
    done
}

case $1 in
check-address) may_listen "$2" ;;

# door <address> <port>...: from the private address to the same ports on 127.0.0.1.
door)
    address=$2
    shift 2
    is_private "$address" || { log "Error: $address is not a private address, so nothing listens."; exit 1; }
    until interface_of "$address" > /dev/null; do pause 2; done
    may_listen "$address"
    ports=
    for port in "$@"; do
        nc -lk -s "$address" -p "$port" -e nc 127.0.0.1 "$port" &
        ports="$ports $!"
    done
    log "Listening on $address, ports $*"
    while true; do
        for port in $ports; do kill -0 "$port" 2> /dev/null || exit 1; done
        pause 5
    done
    ;;

# tunnel <port> <target> [folder with keys]: the main's end.
tunnel)
    pins=$(allowed "${4:-/tunnel/pins}")
    if [ -z "$pins" ]; then
        log "No machine may come in yet."
        while true; do pause 3600; done
    fi
    # That of a code ends by itself, also if spare.sh was killed.
    limit=
    [ -z "${4:-}" ] || limit="timeout 1260"
    # shellcheck disable=SC2086 # One word for each.
    exec $limit ghostunnel --cert /tunnel/cert.pem --key /tunnel/key.pem --min-tls-version TLS1.3 \
        --shutdown-timeout 1s --close-timeout 5s --quiet conns server --listen "0.0.0.0:$2" --target "$3" --unsafe-target \
        --skip-resolve $pins
    ;;

# way <address of the main> <port>: the spare's end.
way)
    exec ghostunnel --cert /tunnel/cert.pem --key /tunnel/key.pem --min-tls-version TLS1.3 \
        --shutdown-timeout 1s --close-timeout 5s --quiet conns client --listen "0.0.0.0:$3" --unsafe-listen --target "$2:$3" \
        --verify-spki-pin "sha256:$(cat /tunnel/main-pin)"
    ;;

beat)
    while true; do
        # What it says is for the host, and is empty nearly always.
        said=$(psql -qAtX -h /run/postgresql -U null9 -d spares -v ON_ERROR_STOP=1 \
            -c "SELECT beat()" 2>&1) || log "The database does not answer."
        [ -z "$said" ] || log "$said"
        pause 10
    done
    ;;

fetch)
    ask() { psql -qAtX -F ' ' -h /run/postgresql -U null9 -d null9 -v ON_ERROR_STOP=1 -c "$1" 2> /dev/null; }
    name_of() { echo "/files/${1#"${1%??}"}/$1"; }
    while true; do
        # The first list comes before the second, and only a database that follows counts, so
        # nothing is deleted by mistake.
        find /files -mindepth 2 -maxdepth 2 -type f -path '/files/[0-9a-f][0-9a-f]/*' \
            -exec stat -c '%n %s' {} + | sed 's|.*/||' | LC_ALL=C sort > /tmp/here
        if [ "$(ask 'SELECT pg_is_in_recovery()')" = t ] &&
            ask "SELECT id, size FROM files WHERE uploaded" > /tmp/unsorted; then
            LC_ALL=C sort /tmp/unsorted > /tmp/named
            fetched=0 deleted=0 failed=0
            LC_ALL=C comm -23 /tmp/here /tmp/named > /tmp/extra
            while read -r id _; do
                rm -f "$(name_of "$id")"
                deleted=$((deleted + 1))
            done < /tmp/extra
            LC_ALL=C comm -13 /tmp/here /tmp/named > /tmp/missing
            mkdir -p /files/partial
            while read -r id size; do
                to=$(name_of "$id") new=/files/partial/spare
                if wget -q -T 60 -O "$new" "http://spare-files-way:7886/${to#/files/}" 2> /dev/null &&
                    [ "$(stat -c %s "$new")" = "$size" ]; then
                    mkdir -p "${to%/*}"
                    mv "$new" "$to"
                    fetched=$((fetched + 1))
                else
                    rm -f "$new"
                    failed=$((failed + 1))
                fi
            done < /tmp/missing
            [ "$fetched$deleted$failed" = 000 ] ||
                log "Files fetched: $fetched, deleted: $deleted, not there yet: $failed"
        fi
        pause 10
    done
    ;;

# hand-over: answers a machine that joins. The tunnel in front let it in by its code.
hand-over)
    IFS= read -r -t 20 facts
    if [ "$facts" != "$(cat /joining/facts)" ]; then
        echo different
        cat /joining/facts
        exit 0
    fi
    certificate=
    lines=0
    while [ "$lines" -lt 40 ] && IFS= read -r -t 20 line; do
        certificate="$certificate$line
"
        lines=$((lines + 1))
        [ "$line" != "-----END CERTIFICATE-----" ] || break
    done
    # Only one gets through here, whatever comes at the same time.
    # It is on the disk before anything goes out, so a restart doesn't bring the code back.
    mkdir /joining/used 2> /dev/null || { echo used; exit 0; }
    printf %s "$certificate" > /joining/new-certificate
    mv /joining/new-certificate /joining/certificate
    sync
    # Someone compares the certificate on the main machine first, so the code is not enough.
    tries=0
    until [ -e /joining/allowed ]; do
        tries=$((tries + 1))
        if [ -e /joining/refused ] || [ "$tries" -gt 300 ]; then echo refused; exit 0; fi
        # So that the other end notices when this one is gone.
        echo wait
        sleep 1
    done
    cat /joining/bundle
    echo end
    # Without this answer, the machine may have got only half of it.
    if IFS= read -r -t 30 answer && [ "$answer" = complete ]; then
        touch /joining/complete
        echo noted
    else
        touch /joining/broken
    fi
    ;;

# ask <address of the main>: the other end of that. Leaves the answer in /joining/answer.
ask)
    ghostunnel --cert /joining/certificate --key /joining/key --min-tls-version TLS1.3 --quiet conns \
        client --listen 127.0.0.1:7887 --target "$2:7887" \
        --verify-spki-pin "sha256:$(cat /joining/main-pin)" 2> /joining/log &
    tunnel=$!
    for _ in $(seq 50); do
        ! nc -z 127.0.0.1 7887 || break
        sleep 0.1
    done
    mkfifo /joining/to-main
    nc 127.0.0.1 7887 < /joining/to-main > /joining/answer &
    talk=$!
    exec 3> /joining/to-main
    cat /joining/facts /tunnel/cert.pem >&3
    # nc doesn't end when the other end is gone, so silence counts as that.
    silent=0 size=0
    while [ "$silent" -lt 100 ]; do
        case $(tail -n 1 /joining/answer) in
            end) echo complete >&3; sleep 0.3 ;;
            noted | refused | used | null9-join-*) break ;;
        esac
        sleep 0.1
        silent=$((silent + 1))
        now=$(wc -c < /joining/answer)
        [ "$now" = "$size" ] || silent=0
        size=$now
    done
    exec 3>&-
    kill "$talk" "$tunnel" 2> /dev/null || true
    [ "$(tail -n 1 /joining/answer)" = noted ]
    ;;

*) log "Error: no part is called $1"; exit 2 ;;
esac
