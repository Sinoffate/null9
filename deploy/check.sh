#!/bin/sh
# Looks at how this machine and the Null9 server on it are set up, and says what is wrong and what
# to do. It changes nothing, and asks nobody but this machine and the server's own name.
set -u
export LC_ALL=C

for_help=false
case "$#:${1:-}" in
    0:) ;;
    1:--for-help) for_help=true ;;
    *)
        echo "Usage: $0 [--for-help]" >&2
        echo "Use --for-help to leave out names and addresses, so that you can post the result." >&2
        exit 2
        ;;
esac
cd "$(dirname "$0")" || exit 2
if [ -e .env ] && [ ! -r .env ]; then
    echo "Error: this needs the right to read deploy/.env. Run it as root, or with sudo in front." >&2
    exit 2
fi

proc=${NULL9_CHECK_PROC:-/proc} # Only test_check.py changes this.
guide=https://github.com/Sinoffate/null9/blob/main/docs/self-hosting.md
fine=0 worth=0 broken=0

# One result: how it is, what was seen, and if it isn't fine, what to do and where the guide has it.
say() {
    case $1 in
        fine) fine=$((fine + 1)) ;;
        worth) worth=$((worth + 1)) && set -- "worth a look" "$2" "$3" "$4" ;;
        broken) broken=$((broken + 1)) ;;
    esac
    printf '%-14s%s\n' "$1" "$2"
    [ $# -lt 3 ] || printf '%14s%s\n%14s%s\n' '' "What to do: $3" '' "Guide: $guide#$4"
}
# What --for-help shows in place of a name or an address.
hide() { if [ "$for_help" = true ]; then echo "$2"; else echo "$1"; fi; }
# Only these, without running the file. Docker Compose prefers the environment, too.
env_file() { [ ! -e .env ] || sed -n "s/^$1=//p" .env | tail -n 1; }
has() { command -v "$1" > /dev/null; }
join() { echo "$1" | awk '{ for (i = 1; i <= NF; i++) printf "%s%s", (i == 1 ? "" : i == NF ? " and " : ", "), $i }'; }

# Docker and the machine

docker_works=false
look_at_docker() {
    if ! has docker; then
        say broken "Docker is not installed." "Install it with the commands in the guide." install-docker
        return
    fi
    if ! version=$(docker version --format '{{.Server.Version}}' 2>&1); then
        case $version in
            *"permission denied"*)
                say broken "You may not use Docker." "Run this as root, or with sudo in front." install-docker ;;
            *)
                say broken "Docker is installed but does not run." \
                    "Start it with: systemctl enable --now docker. On Unraid, turn it on under Settings, Docker." install-docker ;;
        esac
        return
    fi
    docker_works=true
    if [ "$(docker info --format '{{.OperatingSystem}}' 2> /dev/null)" = "Docker Desktop" ]; then
        say broken "This is Docker Desktop. It can't give the media server the machine's real address, so calls fail." \
            "Install Docker Engine on a Linux machine instead." install-docker
    fi
    if [ "${version%%.*}" -lt 25 ] 2> /dev/null; then
        say broken "Docker $version is too old." "Update it to 25 or newer." install-docker
    elif ! compose=$(docker compose version --short 2> /dev/null); then
        say broken "Docker's Compose plugin is not installed." "Install it with the commands in the guide." install-docker
    elif ! echo "${compose#v}" | awk -F. '{ exit !($1 > 2 || ($1 == 2 && $2 >= 24)) }'; then
        say broken "Docker Compose $compose is too old." "Update it to 2.24 or newer." install-docker
    else
        say fine "Docker $version and Docker Compose ${compose#v} are new enough."
    fi
}

# The same limits as in the app, under "Health".
look_at_disk() {
    left=$(df -kP "$1" 2> /dev/null | awk 'NR == 2 && $3 + $4 > 0 { print $1, int($4 / 1000000), int($4 * 100 / ($3 + $4)) }')
    [ -n "$left" ] || return 0
    percent=${left##* } left=${left% *}
    gigabytes=${left##* }
    # One line for each disk.
    [ "${left% *}" != "${seen_disk:-}" ] || return 0
    seen_disk=${left% *}
    what="The disk with $2 has $gigabytes GB free, which is $percent%."
    if [ "$percent" -lt 5 ] || [ "$gigabytes" -lt 1 ]; then
        say broken "$what" "Make room, before the database can't write any more." before-the-machine-runs-full
    elif [ "$percent" -lt 15 ] || [ "$gigabytes" -lt 5 ]; then
        say worth "$what" "Make room soon. Building a new version needs some, too." before-the-machine-runs-full
    else
        say fine "$what"
    fi
}
look_at_machine() {
    case $(uname -m) in
        x86_64 | aarch64 | arm64) ;;
        *) say broken "Null9 does not run on this kind of processor, $(uname -m)." \
            "Use a machine with x86-64 or 64-bit ARM." what-you-need ;;
    esac
    look_at_disk . "Null9's folder"
    if [ "$docker_works" = true ]; then
        look_at_disk "$(docker info --format '{{.DockerRootDir}}' 2> /dev/null)" "Docker's data and the database"
    fi
    memory=$(awk '$1 == "MemTotal:" { all = $2 } $1 == "MemAvailable:" { free = $2 }
        END { if (all && free != "") print int(free / 1000), int(free * 100 / all) }' "$proc/meminfo" 2> /dev/null)
    [ -n "$memory" ] || return 0
    what="${memory% *} MB of memory are free, which is ${memory#* }%."
    if [ "${memory#* }" -lt 10 ]; then
        say worth "$what" "Stop programs that you don't need. With ZFS, its cache counts as used, so there it can be all right." \
            before-the-machine-runs-full
    else
        say fine "$what"
    fi
}

# The parts of Null9

domain=$(env_file NULL9_DOMAIN)
address=$(env_file NULL9_PUBLIC_IP)
site=$(env_file NULL9_SITE)
# A spare has a name of its own.
name=$(env_file NULL9_MACHINE_NAME)
name=${name:-$domain}
https_port=${NULL9_HTTPS_PORT:-443}
# The port for another web proxy, if there is one.
proxy_port=
case $site in http://:*) proxy_port=${site#http://:} ;; esac
shown_name=$(hide "The name $name" "The server's name")
url=https://$name
[ "$https_port" = 443 ] || url=$url:$https_port
shown_url=$(hide "$url" "the server's address")

running=' ' not_running='' starting=false standing_by=false started=false pids=' '
is_running() { case $running in *" $1 "*) ;; *) return 1 ;; esac; }
look_at_parts() {
    if [ -z "$domain" ]; then
        say worth "Null9 is not set up in this folder yet." "Run setup.sh with the name of your server." start-it
        return
    fi
    [ "$docker_works" = true ] || return 0
    found=$(docker ps -a --filter "label=com.docker.compose.project=${COMPOSE_PROJECT_NAME:-null9}" --format \
        '{{.ID}}|{{.State}}|{{.Status}}|{{.Label "com.docker.compose.oneoff"}}|{{.Label "com.docker.compose.service"}}|{{.Label "com.docker.compose.project.working_dir"}}' |
        grep -v '|True|')
    if [ -z "$found" ]; then
        say worth "Null9 is set up but was not started yet." "Start it with: docker compose up -d" start-it
        return
    fi
    started=true
    folder=$(echo "$found" | sed -n 's/.*|server|//p' | head -n 1)
    if [ -d "$folder" ] && [ "$(cd "$folder" && pwd -P)" != "$(pwd -P)" ]; then
        say broken "This is not your server's folder. Your server is in $(hide "$folder" "another one")." \
            "Go to that folder, and run check.sh there." update
    fi
    if ! parts=$(docker compose config --services 2> /dev/null); then
        say broken "Docker Compose can't read the server's settings." \
            "Run docker compose config -q, which says where the mistake is." look-after-it
        parts="server database livekit caddy"
    fi
    # Those that are left over from before don't count.
    for part in $(echo "$parts" | sort); do
        line=$(echo "$found" | grep "|$part|" | head -n 1)
        state=$(echo "$line" | cut -d '|' -f 2)
        status=$(echo "$line" | cut -d '|' -f 3)
        again=0
        if [ "$state" = running ]; then
            about=$(docker inspect --format '{{.RestartCount}} {{.State.Pid}}' "${line%%|*}" 2> /dev/null)
            again=${about% *}
            pids="$pids${about#* } "
        fi
        case $state:${again:-0}:$status in
            running:*unhealthy*) not_running="$not_running $part" ;;
            running:0:*second* | running:*"health: starting"*) running="$running$part " starting=true ;;
            # It came up a moment ago, and not for the first time.
            running:*second*) not_running="$not_running $part" ;;
            running:*) running="$running$part " ;;
            *) not_running="$not_running $part" ;;
        esac
    done
    for part in $not_running; do
        case $part in
            livekit) what="\"livekit\" does not run, so people can chat but not join calls." ;;
            caddy) what="\"caddy\" does not run, so nobody can reach the server." ;;
            server | database) what="\"$part\" does not run, so nobody can sign in." ;;
            *) what="\"$part\" does not run." ;;
        esac
        say broken "$what" "Run docker compose up -d. If that doesn't help, docker compose logs --tail 5 $part says why." \
            check-that-it-keeps-running
    done
    if [ -z "$not_running" ] && [ "$starting" = true ]; then
        say worth "All parts of Null9 run, but some started only a moment ago." \
            "Wait a minute and run this again, to see whether they keep running." check-that-it-keeps-running
    elif [ -z "$not_running" ]; then
        # shellcheck disable=SC2086 # One word for each.
        say fine "All parts of Null9 run: $(join "$running")."
    fi
    number=$(env_file NULL9_MACHINE_NUMBER)
    if [ -n "$number" ] && { [ ! -e spare/takeover/record ] || [ -r spare/takeover/record ]; } &&
        [ "$(NULL9_RECORD=spare/takeover/record sh spare-parts.sh in-charge 2> /dev/null)" != "$number" ]; then
        standing_by=true
        say fine "Another machine is in charge, so this one lets nobody in. See ./spare.sh status."
    fi
}

# The ports

# The sockets that wait on a port, each with its number. From the files of Linux, because not every
# machine has a program for it. "here" counts only what is in the way of a port on 127.0.0.1.
sockets() {
    hex=$(printf %04X "$2")
    state=0A
    [ "$1" = tcp ] || state=07
    awk -v port="$hex" -v state="$state" -v where="${3:-}" '
        { split($2, at, ":") }
        at[2] == port && $4 == state && (where == "" || at[1] ~ /^0+$/ || at[1] ~ /0100007F$/) { print $10 }
    ' "$proc/net/$1" "$proc/net/$1"6 2> /dev/null
}
# The process with that socket and its name. Only root sees those of others.
owner() {
    pid=
    for socket in $1; do
        # shellcheck disable=SC2012 # The names of processes are numbers.
        pid=$(ls -l "$proc"/[0-9]*/fd 2> /dev/null | awk -v socket="socket:[$socket]" '
            /:$/ { at = $0 } $NF == socket { split(at, parts, "/"); print parts[length(parts) - 1]; exit }')
        [ -z "$pid" ] || break
    done
    # A program picks its own name, so don't let it write anything else to the screen.
    owner=$([ -z "$pid" ] || tr -cd 'A-Za-z0-9._-' < "$proc/$pid/comm" 2> /dev/null)
    case $owner in
        '') owner="another program" ;;
        docker-proxy) owner="another container" ;;
        *) owner="the program \"$owner\"" ;;
    esac
}
taken=false ours='' free=''
look_at_port() {
    protocol=$1 port=$2 part=$3 where=${4:-}
    found=$(sockets "$protocol" "$port" "$where")
    if is_running "$part"; then
        if [ -n "$found" ]; then
            ours="$ours $port"
        elif [ "$starting" = false ]; then
            taken=true
            say broken "\"$part\" runs, but does not listen on port $port." \
                "Run docker compose restart $part. If that doesn't help, docker compose logs $part says why." check-that-it-keeps-running
        fi
        return
    fi
    if [ -z "$found" ]; then
        free="$free $port"
        return
    fi
    owner "$found"
    # It starts again and again, and holds its own port for a moment.
    case "$pids" in *" ${pid:-none} "*) return ;; esac
    taken=true
    what="Port $port ($(echo "$protocol" | tr '[:lower:]' '[:upper:]')) is in use by $owner, and Null9 needs it."
    case $port:$domain in
        "$http_port:" | "$https_port:")
            say worth "$what" "If that is a web proxy, give setup.sh a free port with --proxy-port. Otherwise stop it." \
                if-the-machine-already-has-a-web-proxy ;;
        "$http_port:"* | "$https_port:"*)
            say broken "$what" "Stop it. If it is a web proxy, run setup.sh again with --proxy-port and a free port." \
                if-the-machine-already-has-a-web-proxy ;;
        "$proxy_port:"*)
            say broken "$what" "Run setup.sh again with another port after --proxy-port, and change it in your proxy too." \
                if-the-machine-already-has-a-web-proxy ;;
        *) say broken "$what" "Stop that program, or give it another port." what-you-need ;;
    esac
}
look_at_ports() {
    # Without Docker's word, Null9's own ports would look taken.
    [ "$docker_works" = true ] || ! has docker || return 0
    http_port=${NULL9_HTTP_PORT:-80}
    if [ -n "$proxy_port" ]; then
        look_at_port tcp "$proxy_port" caddy
    else
        look_at_port tcp "$http_port" caddy
        look_at_port tcp "$https_port" caddy
    fi
    look_at_port tcp 7881 livekit
    look_at_port udp 7882 livekit
    look_at_port udp 3478 livekit
    look_at_port tcp 7880 livekit here
    look_at_port tcp 7879 server here
    [ -z "$ours" ] || say fine "Null9 listens on the ports$(join "$ours" | sed 's/^/ /')."
    if [ "$taken" = false ] && [ -n "$free" ]; then
        say fine "Nothing else uses the ports$(join "$free" | sed 's/^/ /')."
    fi
}

# The name and the address

kind() {
    case $1 in
        127.*) echo own ;;
        10.* | 192.168.* | 172.1[6-9].* | 172.2[0-9].* | 172.3[01].*) echo private ;;
        # From 100.64 to 100.127. Tailscale uses the same.
        100.6[4-9].* | 100.[7-9][0-9].* | 100.1[01][0-9].* | 100.12[0-7].*) echo shared ;;
        *) echo public ;;
    esac
}
has_address() { ip -o addr 2> /dev/null | awk -v want="$1" '{ sub("/.*", "", $4) } $4 == want { found = 1 } END { exit !found }'; }
look_at_name() {
    [ -n "$domain" ] || return 0
    if [ "$domain" = localhost ]; then
        say worth "The server is set up as \"localhost\", so only this machine can reach it." \
            "Run setup.sh with a name that others can reach." start-it
        return
    fi
    shown=$(hide "$address" "a $(kind "$address") address")
    case $domain:$(kind "$address") in
        *.ts.net:shared)
            has_address "$address" || say broken "This machine does not have its Tailscale address $shown." \
                "Start Tailscale. If the address is a new one, run setup.sh again with it." reach-it-over-tailscale ;;
        *:shared)
            say broken "Null9 gives apps $shown, but internet providers share such addresses between customers. Nobody outside can reach it." \
                "Ask your provider for a public IPv4 address of your own, or use Tailscale." what-you-need ;;
        *:private)
            say worth "Null9 gives apps $shown, so only people on your own network can call." \
                "For others, run setup.sh again with your public address at the end." start-it ;;
    esac

    leads=$(getent ahostsv4 "$name" | awk '!seen[$1]++ { print $1 }')
    first=$(echo "$leads" | head -n 1)
    if [ -z "$first" ]; then
        say broken "$shown_name leads to no IPv4 address." "Add a DNS A record that points to your public address. A new one can take an hour." what-you-need
        return
    fi
    to=$(hide "$first" "a $(kind "$first") address")
    if echo "$leads" | grep -qFx "$address"; then
        say fine "$shown_name leads to $shown, which is what Null9 gives apps for calls."
    elif [ "$(kind "$first")" != public ]; then
        say worth "$shown_name leads to $to when this machine asks, and not to $shown. That is right only if your own network answers for it." \
            "Open the server on a phone with Wi-Fi turned off, to see what others get." what-you-need
    elif [ -n "$proxy_port" ]; then
        say worth "$shown_name leads to $to, but Null9 gives apps $shown for calls. That is right only if your web proxy is at another address." \
            "If your address changed, run setup.sh and then docker compose up -d as you did at first." start-it
    else
        say broken "$shown_name leads to $to, but Null9 gives apps $shown for calls." \
            "If your address changed, run setup.sh and then docker compose up -d as you did at first. Otherwise correct the DNS record." start-it
    fi
    # Apps and Let's Encrypt try this one first.
    for six in $(getent ahostsv6 "$name" | awk '$1 !~ /^::ffff:/ && !seen[$1]++ { print $1 }'); do
        has_address "$six" || {
            say worth "$shown_name also leads to an IPv6 address, which this machine does not have." \
                "Delete the DNS AAAA record, unless you know that it leads here." what-you-need
            break
        }
    done
}

# The certificate, and the way in by the name

# Asks for a page, and notes what came back.
ask() {
    answer=$(curl -q -sv --http1.1 --noproxy '*' --max-time 10 -w '\nstatus %{http_code}\n' "$@" 2>&1)
    failed=$?
    status=$(echo "$answer" | sed -n 's/^status //p' | tail -n 1)
}
is_null9() { [ "$failed" = 0 ] && echo "$answer" | grep -q 'This is a Null9 server\.'; }
days_left() {
    until=$(echo "$answer" | sed -n 's/^\* *expire date: //p' | tail -n 1)
    until=$([ -z "$until" ] || date -d "$until" +%s 2> /dev/null)
    days=$([ -z "$until" ] || echo $(((until - $(date +%s)) / 86400)))
}
renews() { if [ -n "$proxy_port" ]; then echo "Your web proxy"; else echo "Null9"; fi; }
# After ask() with the same address. Fails if apps would refuse the certificate.
look_at_certificate() {
    case $failed in
        35) say broken "There is no certificate yet, so no app can connect." \
            "Check that ports 80 and 443 reach this machine from the internet. $(renews) then tries again by itself. Its log says more." what-you-need
            return 1 ;;
        51 | 60)
            ask -k "$@"
            days_left
            if [ "${days:-0}" -lt 0 ]; then
                say broken "The certificate ran out $((-days)) days ago." \
                    "$(renews) should renew it by itself. Check that ports 80 and 443 reach this machine from the internet." what-you-need
            else
                say broken "The certificate is for another name, or nobody trusts it, so apps refuse it." \
                    "$(renews) should get one from Let's Encrypt for exactly this name. Its log says why it has none." start-it
            fi
            return 1 ;;
    esac
    days_left
    if [ -z "$days" ]; then
        say fine "The certificate is good."
    elif [ "$days" -lt 7 ]; then
        say worth "The certificate ends in less than $([ "$days" = 0 ] && echo "a day" || echo "$((days + 1)) days")." \
            "$(renews) should have renewed it by now. Check that ports 80 and 443 reach this machine from the internet." what-you-need
    else
        say fine "The certificate is good for $days more days."
    fi
}
look_from_here() {
    [ "$started" = true ] && is_running caddy || return 0
    if ! has curl; then
        say worth "The certificate was not looked at, because curl is not installed." "Install curl and run this again." what-you-need
        return
    fi
    if [ -n "$proxy_port" ]; then
        here=http://127.0.0.1:$proxy_port
        ask "$here/"
        if ! is_null9; then
            say broken "Null9 does not answer on port $proxy_port, where your web proxy should find it." \
                "Run docker compose logs --tail 5 caddy, which says why." if-the-machine-already-has-a-web-proxy
            return
        fi
    else
        here=$url
        set -- --resolve "$name:$https_port:127.0.0.1"
        ask "$@" "$url/"
        case $failed in
            0 | 35 | 51 | 60) look_at_certificate "$@" "$url/" || return ;;
            *) return ;; # The ports have said it.
        esac
    fi
    if [ "$standing_by" = false ] && is_running server; then
        ask "$@" "$here/api/v1/about"
        if [ "$status" != 200 ] && [ "$starting" = false ]; then
            say broken "The Null9 server runs but does not answer." "Run docker compose logs --tail 20 server, which says why." look-after-it
        fi
    fi
    [ "$name" != localhost ] || return 0

    # The way that people take.
    ask "$url/"
    if [ -n "$proxy_port" ]; then
        case $failed in 0 | 35 | 51 | 60) look_at_certificate "$url/" || return ;; esac
        case $status in
            502 | 503 | 504)
                say broken "Your web proxy gets no answer from Null9." \
                    "Send the name to http (not https), this machine's own address and port $proxy_port." if-the-machine-already-has-a-web-proxy
                return ;;
        esac
    fi
    if ! is_null9; then
        if [ "$failed" = 0 ] && [ -n "$proxy_port" ]; then
            say broken "Something else than Null9 answers at $shown_url (status $status)." \
                "In your web proxy, send the name to http, this machine's own address and port $proxy_port." if-the-machine-already-has-a-web-proxy
        else
            say worth "This machine can't reach itself by its name. Many home routers can't do that, and then it says nothing about the way from outside." \
                "Open $shown_url on a phone with Wi-Fi turned off. If that fails too, forward the ports in your router." what-you-need
        fi
        return
    fi
    say fine "Null9 answers at $shown_url, seen from here."
    ask -H 'Connection: Upgrade' -H 'Upgrade: websocket' -H 'Sec-WebSocket-Version: 13' \
        -H "Sec-WebSocket-Key: $(head -c 16 /dev/urandom | base64)" "$url/live-check"
    if echo "$answer" | grep -q '^live: no'; then
        say broken "The web proxy in front of Null9 doesn't pass on live connections, so messages and calls don't arrive." \
            "Turn on WebSockets in the proxy." if-the-machine-already-has-a-web-proxy
    elif echo "$answer" | grep -q '^live: yes'; then
        [ -z "$proxy_port" ] || say fine "Your web proxy passes on live connections."
    else
        say worth "Whether live connections get through could not be seen. The web part may be from an older version." \
            "Run docker compose up -d --force-recreate, which ends calls, and then this again." update
    fi
}

echo "The setup of this Null9 server"
echo
look_at_docker
look_at_machine
look_at_parts
look_at_ports
look_at_name
look_from_here

echo
echo "$broken broken, $worth worth a look, $fine fine."
if [ -n "$proxy_port" ]; then ports="TCP 7881, UDP 7882 and UDP 3478"; else ports="TCP 80, 443 and 7881, and UDP 7882 and 3478"; fi
case $domain in
    *.ts.net) ;;
    *)
        echo "This can't see your router or a firewall. Both have to let in $ports."
        echo "To be sure, try a call with a phone that has Wi-Fi turned off."
        ;;
esac
[ "$for_help" = true ] || echo "To ask for help, post what ./check.sh --for-help says. It leaves out names and addresses."
[ "$broken" = 0 ]
