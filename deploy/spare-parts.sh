#!/bin/sh
# What runs inside the containers of compose.spare.yaml, one part in each.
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

# The machine in charge, by the record that the Null9 server here keeps. The server checks its
# signature before it keeps it. Without any, it is the first one.
in_charge() {
    # While its key is changed, there is a second line, which says the same.
    body=$(head -n 1 "${NULL9_RECORD:-/takeover/record}" 2> /dev/null | cut -d . -f 2 | tr '_-' '/+')
    case $((${#body} % 4)) in 2) body=$body== ;; 3) body=$body= ;; esac
    number=$(printf %s "$body" | base64 -d 2> /dev/null | sed -n 's/.*"machine":\([0-9][0-9]*\)[,}].*/\1/p')
    echo "${number:-1}"
}
is_in_charge() { [ "$(in_charge)" = "$NULL9_MACHINE_NUMBER" ]; }
# /known/ways has a line for each of the other machines: its number, the port of the way to it
# on 127.0.0.1, its private address and the hash of its key.
pins() {
    while read -r _ _ _ pin; do [ -z "$pin" ] || printf ' --allow-spki-pin sha256:%s' "$pin"; done < /known/ways
}

# Runs what "$@" prints, and starts it anew when that changes. While it prints nothing, nothing
# runs.
follow() {
    last='' child=
    while true; do
        now=$("$@") || now=$last
        if [ "$now" != "$last" ] || { [ -n "$child" ] && ! kill -0 "$child" 2> /dev/null; }; then
            [ -z "$child" ] || { kill "$child" 2> /dev/null && wait "$child"; } || true
            child=
            if [ -n "$now" ]; then
                # shellcheck disable=SC2086 # One word for each.
                ghostunnel --cert /tunnel/cert.pem --key /tunnel/key.pem --min-tls-version TLS1.3 \
                    --shutdown-timeout 1s --close-timeout 5s --quiet conns $now &
                child=$!
            fi
            last=$now
        fi
        pause 2
    done
}
# Lets in the other machines, and passes them on.
server_for() {
    allowed=$(pins)
    [ -z "$allowed" ] || echo "server --listen $1 --target $2 --unsafe-target --skip-resolve$allowed"
}
while_in_charge() { ! is_in_charge || "$@"; }
# To the machine in charge, unless that is this one.
way_to_main() {
    ! is_in_charge || return 0
    awk -v main="$(in_charge)" -v port="$1" '$1 == main {
        print "client --listen 0.0.0.0:" port " --unsafe-listen --target " $3 ":" port " --verify-spki-pin sha256:" $4 }' /known/ways
}
# To the Null9 server of the machine that has this port.
way_to() {
    awk -v port="$1" '$2 == port {
        print "client --listen 127.0.0.1:" port " --target " $3 ":7888 --verify-spki-pin sha256:" $4 }' /known/ways
}

ask_spares() { psql -qAtX -F ' ' -h /run/postgresql -U null9 -d spares -v ON_ERROR_STOP=1 -c "$1"; }
keep() {
    if [ ! -e "/known/$1" ] || [ "$2" != "$(cat "/known/$1")" ]; then
        printf '%s\n' "$2" > "/known/$1.new"
        mv "/known/$1.new" "/known/$1"
    fi
}
# Notes which machines the database names. The host changes them there, on the machine in
# charge, and they are copied with everything else.
note() {
    ways=$(ask_spares "SELECT number, port, address, pin FROM known($NULL9_MACHINE_NUMBER) WHERE port IS NOT NULL ORDER BY number") || return 1
    list=$(ask_spares "SELECT json_build_object('group', (SELECT group_id FROM sign_of_life), 'machines',
        json_agg(json_strip_nulls(json_build_object('number', number, 'address', 'https://' || name,
            'ask', 'http://127.0.0.1:' || port,
            'moved', CASE WHEN port IS NULL AND number <> $NULL9_MACHINE_NUMBER THEN true END)) ORDER BY number)) FROM known($NULL9_MACHINE_NUMBER)") || return 1
    keep ways "$ways"
    keep machines.json "$list"
}

case $1 in
check-address) may_listen "$2" ;;
is-private) is_private "$2" ;;
in-charge) in_charge ;;
# What each other machine with this server's data has to have from secrets/, and what each has of
# its own. The one list for spares and for moving. test_move.py fails if something is in neither.
# A move also takes the certificate for the host's login service. For a spare, the host copies it.
copied-keys) echo two-factor-key spare-key link-key login-client-secret ai-key ;;
moved-keys) echo two-factor-key spare-key link-key login-client-secret login-ca.pem ai-key ;;
own-keys) echo livekit-keys.yaml livekit-api-key livekit-api-secret call-signing-key setup-code ;;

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

# tunnel <port> <target>: the end of the machine in charge.
tunnel) follow while_in_charge server_for "0.0.0.0:$2" "$3" ;;

# way <port>: the other end.
way) follow way_to_main "$2" ;;

# ask: how the Null9 servers of all machines reach each other.
ask)
    # One for each of the other machines. There are never more than four.
    for port in 7891 7892 7893 7894; do follow way_to "$port" & done
    follow server_for 127.0.0.1:7888 127.0.0.1:7879
    ;;

# join-tunnel: lets in whoever has the code. It ends by itself, also if spare.sh was killed.
join-tunnel)
    exec timeout 1260 ghostunnel --cert /tunnel/cert.pem --key /tunnel/key.pem --min-tls-version TLS1.3 \
        --shutdown-timeout 1s --close-timeout 5s --quiet conns server --listen 0.0.0.0:7887 --target spare-join:8080 \
        --unsafe-target --skip-resolve --allow-spki-pin "sha256:$(cat /joining/pins/code)"
    ;;

note) note ;;

beat)
    while true; do
        # A machine that was replaced may still have a database that takes changes. It must not
        # speak of spares that are none of its own any more.
        if is_in_charge; then
            # What it says is for the host, and is empty nearly always.
            said=$(ask_spares "SELECT beat($NULL9_MACHINE_NUMBER)" 2>&1) || log "The database does not answer."
            [ -z "$said" ] || log "$said"
        fi
        note 2> /dev/null || true
        # The database of a machine that was replaced, see spare.sh.
        find /aside -type f -mtime +30 -exec rm {} +
        pause 10
    done
    ;;

fetch)
    ask() { psql -qAtX -F ' ' -h /run/postgresql -U null9 -d null9 -v ON_ERROR_STOP=1 -c "$1" 2> /dev/null; }
    # The path and size of every file. A GIF of a server is on the disk once, however many
    # messages it is in. What only a report still holds is in a folder of its own. While this
    # machine was updated and the other one not yet, there is neither.
    which="SELECT CASE WHEN to_regclass('public.gifs') IS NULL OR to_regclass('public.report_files') IS NULL
        THEN 'SELECT right(id::text, 2) || ''/'' || id, size FROM files WHERE uploaded'
        ELSE 'SELECT right(id::text, 2) || ''/'' || id, size FROM files WHERE uploaded AND gif_id IS NULL
            UNION ALL SELECT right(id::text, 2) || ''/'' || id, size FROM gifs
            UNION ALL SELECT DISTINCT ''kept/'' || file_id, size FROM report_files k WHERE kept
                AND NOT EXISTS (SELECT FROM files f WHERE f.id = k.file_id AND f.gif_id IS NULL)' END"
    while true; do
        # The first list comes before the second, and only a database that follows counts, so
        # nothing is deleted by mistake.
        find /files -mindepth 2 -maxdepth 2 -type f \( -path '/files/[0-9a-f][0-9a-f]/*' -o -path '/files/kept/*' \) \
            -exec stat -c '%n %s' {} + | sed 's|^/files/||' | LC_ALL=C sort > /tmp/here
        if [ "$(ask 'SELECT pg_is_in_recovery()')" = t ] &&
            stored=$(ask "$which") && ask "$stored" > /tmp/unsorted; then
            LC_ALL=C sort /tmp/unsorted > /tmp/named
            fetched=0 deleted=0 failed=0
            LC_ALL=C comm -23 /tmp/here /tmp/named > /tmp/extra
            LC_ALL=C comm -13 /tmp/here /tmp/named > /tmp/missing
            # After a message is hidden or shown again, its file has another place. The copy here
            # goes along, because the other machine could be gone a moment later.
            while read -r path size; do
                id=${path##*/}
                case $path in kept/*) to=${id#"${id%??}"}/$id ;; *) to=kept/$id ;; esac
                if grep -qxF "$to $size" /tmp/missing; then
                    mkdir -p "/files/${to%/*}"
                    mv "/files/$path" "/files/$to"
                else
                    rm -f "/files/${path:?}"
                    deleted=$((deleted + 1))
                fi
            done < /tmp/extra
            mkdir -p /files/partial
            while read -r path size; do
                [ ! -e "/files/$path" ] || continue
                to=/files/$path new=/files/partial/spare
                if wget -q -T 60 -O "$new" "http://spare-files-way:7886/$path" 2> /dev/null &&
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
    # Where the other machine can be reached. spare.sh checks it.
    IFS= read -r -t 20 where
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
    printf '%s\n' "$where" > /joining/where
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

# knock: the other end of that. Leaves the answer in /joining/answer.
knock)
    ghostunnel --cert /joining/certificate --key /joining/key --min-tls-version TLS1.3 --quiet conns \
        client --listen 127.0.0.1:7887 --target "$(cat /joining/address):7887" \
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
    cat /joining/facts /joining/where /tunnel/cert.pem >&3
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
