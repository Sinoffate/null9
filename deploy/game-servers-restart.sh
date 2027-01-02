#!/bin/sh
# Restarts the group's game servers when the Null9 server asks for that. It runs in a
# container with Docker's socket, so it has full control of the machine. Keep it short.
#
# The Null9 server can only leave an empty file with the id of a game server. This goes
# through its own list, and never lists that folder, opens a file in it or follows a link.
# See docs/decisions/0020.
set -u
umask 022

# From the host's list: an id and the name of a container in each line.
list=/containers
request=/request
# The Null9 server reads this one, and can't see the next.
running=/running
times=/times
busy=/tmp/busy
# Seconds between two restarts of the same game server.
pause=600
# Seconds that a game gets to save, unless its container asks for more.
patience=120
most_patience=600
most_at_once=4

log() { echo "$(date -u +%FT%TZ) $*" >&2; }

# One line for each container. An image can bring any label along, so that one is written as
# JSON: a line break in it must not look like a line about another container.
look() {
    docker ps --all --no-trunc \
        --format '{{.Names}} {{.State}} {{.ID}} {{json (.Label "com.docker.compose.project")}}' \
        > /tmp/look && mv /tmp/look /tmp/all
}

# Sets state and docker_id of the container with exactly this name. One of Null9's own
# counts as missing. Without the quotes, awk takes 010 and 10 for the same name.
find_container() {
    # shellcheck disable=SC2046 # The words are what is wanted.
    set -- $(awk -v name="$1" '$1 "" == name "" { print $2, $3, $4; exit }' /tmp/all)
    state=missing docker_id=
    [ $# -ge 2 ] || return 0
    project=${3#\"}
    case " $OWN_PROJECTS " in *" ${project%\"} "*) return 0 ;; esac
    docker_id=$2
    if [ "$1" = running ]; then state=running; else state=stopped; fi
}

report() {
    look || return 1
    {
        printf '['
        comma=
        while read -r id container; do
            find_container "$container"
            [ ! -e "$busy/$id" ] || state=restarting
            at=null ended=null
            if [ -s "$times/$id" ]; then
                read -r at result < "$times/$id"
                [ "$result" = going ] || ended="\"$result\""
            fi
            printf '%s{"id":"%s","container":"%s","restarted_at":%s,"ended":%s}' \
                "$comma" "$id" "$state" "$at" "$ended"
            comma=,
        done < "$list"
        printf ']'
    } > "$running/new" && mv "$running/new" "$running/containers.json"
}

# Takes an id, the container, and when this began.
restart() {
    wait=$(docker inspect --format '{{.Config.StopTimeout}}' "$2" 2> /dev/null)
    case $wait in
        -1) wait=$most_patience ;; # For ever.
        '' | *[!0-9]*) wait=$patience ;;
    esac
    [ "$wait" -ge "$patience" ] || wait=$patience
    [ "$wait" -le "$most_patience" ] || wait=$most_patience
    result=failed
    if docker restart --timeout "$wait" "$2" > /dev/null; then result=worked; fi
    echo "$3 $result" > "$times/$1"
    log "$1: $result"
    rm -f "${busy:?}/${1:?}"
    : > /tmp/changed
}

# Takes an id and the name of its container.
answer() {
    if [ ! -f "$request/$1" ] && [ ! -L "$request/$1" ]; then return; fi
    # The others wait for their turn.
    if [ ! -e "$busy/$1" ] && [ "$(find "$busy" -type f | wc -l)" -ge "$most_at_once" ]; then return; fi
    rm -f "${request:?}/${1:?}"
    if [ -e "$busy/$1" ]; then return; fi
    now=$(date +%s) last=
    [ ! -s "$times/$1" ] || read -r last _ < "$times/$1"
    if [ -n "$last" ] && [ "$now" -ge "$last" ] && [ $((now - last)) -lt "$pause" ]; then
        log "$1: too soon"
        return
    fi
    look || return
    find_container "$2"
    if [ "$state" != running ]; then
        log "$1: does not run"
        return
    fi
    # Without a note of when this was, the pause would not hold.
    echo "$now going" > "$times/$1" || return
    : > "$busy/$1"
    : > /tmp/changed
    log "$1: restarting"
    restart "$1" "$docker_id" "$now" < /dev/null &
}

trap 'exit 0' TERM INT
mkdir -p "$busy"
# A request from while this was off counts for nothing.
while read -r id _; do rm -f "${request:?}/${id:?}"; done < "$list"
turn=0
while :; do
    while read -r id container; do answer "$id" "$container"; done < "$list"
    if [ $((turn % 5)) -eq 0 ] || [ -e /tmp/changed ]; then
        rm -f /tmp/changed
        report || log "could not say what runs, trying again"
    fi
    turn=$((turn + 1))
    sleep 2
done
