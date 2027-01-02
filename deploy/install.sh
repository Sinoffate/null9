#!/bin/sh
# Sets up a Null9 server on a Linux machine that has Docker. See "Set it up with one command" in
# docs/self-hosting.md. Safe to run again: it goes on where it stopped, and changes nothing on a
# machine that has a server.
#
# What it downloads counts for nothing until it is checked with the keys and hashes in here. After
# a change, docs/self-hosting.md needs the new hash of this file. scripts/check_docs.py says it.
set -eu

# Which versions: "test" until the first stable one is out, then "stable". See docs/releasing.md.
channel="test"
# The same as in app/release-keys/, where only the owner's keys count for stable versions.
main_signer=
backup_signer=
# Only after the owner's keys were replaced: the old one, until a version with a new one is out.
replaced_signer=
test_signer=RWTb26RFPM62oWHkyGQV1Ea3e71sn2/t3T11e9tMLpNs3gHTTaRsgC+Y
# The program that checks signatures, as in updater/Dockerfile.
minisign=https://github.com/jedisct1/minisign/releases/download/0.12/minisign-0.12-linux.tar.gz
minisign_sum=9a599b48ba6eb7b1e80f12f36b94ceca7c00b7a5173c95c3efc88d9822957e73

releases='https://api.github.com/repos/Sinoffate/null9/releases?per_page=100'
downloads=https://github.com/Sinoffate/null9/releases/download
protocol="=https"
guide=https://github.com/Sinoffate/null9/blob/main/docs/self-hosting.md
list=null9-update.json
archive=null9-server-linux-x64.tar.gz
most=1073741824
project=${COMPOSE_PROJECT_NAME:-null9}
http_port=${NULL9_HTTP_PORT:-80}
https_port=${NULL9_HTTPS_PORT:-443}

fail() {
    printf '\nError: %s\n' "$1" >&2
    exit 1
}
step() { printf '\n%s\n' "$1"; }

# --- Before any question ---

problems=0
# What is wrong, and what to type for it.
missing() {
    problems=$((problems + 1))
    printf '\n- %s\n' "$1" >&2
    printf '    %s\n' "$2" >&2
}
is_unraid() { [ -e /etc/unraid-version ]; }
how_to_install() {
    if is_unraid; then
        echo "On Unraid: turn on Docker under Settings, and install Compose Manager Plus from the Apps tab"
        return
    fi
    case " $(sed -n 's/^ID\(_LIKE\)*=//p' /etc/os-release 2> /dev/null | tr -d '"' | tr '\n' ' ') " in
        *" ubuntu "*) echo "sudo apt update && sudo apt install docker.io docker-compose-v2 docker-buildx" ;;
        *" arch "*) echo "sudo pacman -Syu docker docker-compose docker-buildx && sudo systemctl enable --now docker.service" ;;
        *) echo "Follow the steps for your system: https://docs.docker.com/engine/install/" ;;
    esac
}
# Whether version $1 is at least $2.$3.
at_least() { echo "${1#v}" | awk -F. -v a="$2" -v b="$3" '{ exit !($1 > a || ($1 == a && $2 + 0 >= b)) }'; }
look_at_docker() {
    if ! command -v docker > /dev/null; then
        missing "Docker is not installed. Type:" "$(how_to_install)"
        return
    fi
    if ! docker=$(docker version --format '{{.Server.Version}}' 2>&1); then
        case $docker in
            *"permission denied"*) missing "You may not use Docker. Run this as root, such as with:" "sudo sh install.sh" ;;
            *) missing "Docker does not run. Type:" "sudo systemctl enable --now docker" ;;
        esac
        return
    fi
    at_least "$docker" 25 0 || missing "Docker $docker is too old. Null9 needs 25 or newer. Type:" "$(how_to_install)"
    if ! compose=$(docker compose version --short 2> /dev/null); then
        missing "Docker's Compose plugin is not installed. Type:" "$(how_to_install)"
    elif ! at_least "$compose" 2 24; then
        missing "Docker Compose $compose is too old. Null9 needs 2.24 or newer. Type:" "$(how_to_install)"
    fi
    if [ "$(docker info --format '{{.OperatingSystem}}' 2> /dev/null)" = "Docker Desktop" ]; then
        missing "This is Docker Desktop, with which calls fail. Use Docker Engine on a Linux machine:" "$guide#install-docker"
    fi
}

# Finds out whether there is a server, and which folder to go on in. Everything in Docker that
# has our project's name counts, also what was stopped.
ours=false
look_for_server() {
    there=$(docker ps -a --filter "label=com.docker.compose.project=$project" \
        --format '{{.Label "com.docker.compose.project.working_dir"}}' | head -n 1)
    if [ -n "$there" ] && [ -d "$there/../setting-up" ]; then
        # This was run before, and did not finish.
        folder=$(cd "$there/.." && pwd -P)
        ours=true
    elif [ -n "$there" ]; then
        there_is_one "$there"
    fi
    # Keys that we make now would lock a server out of a database that was there before.
    [ ! -e "$folder/setting-up/started" ] || return 0
    if docker volume inspect "${project}_database" > /dev/null 2>&1; then
        there_is_one "Docker's volume ${project}_database, which holds its database"
    fi
    if [ ! -d "$folder/setting-up" ] && [ -n "$(ls -A "$folder" 2> /dev/null)" ]; then
        fail "there is something in $folder already, so nothing was changed. If that is a Null9 server, start it there. Otherwise run this in another folder."
    fi
}
there_is_one() {
    echo "This machine has a Null9 server already, in $1."
    echo "Nothing was changed. To update it: $guide#update"
    exit 1
}

look_at_space() {
    [ -d "$1" ] || return 0
    free=$(df -Pk "$1" 2> /dev/null | awk 'NR == 2 { print int($4 / 1000000) }')
    [ "${free:-9}" -ge 3 ] ||
        missing "Only $free GB are free in $1, and Null9 needs 3 GB to start. To see what Docker uses, type:" "docker system df"
}
# From the files of Linux, because not every machine has a program for it.
is_taken() {
    state=0A
    [ "$1" = tcp ] || state=07
    cat "/proc/net/$1" "/proc/net/${1}6" 2> /dev/null | awk -v port="$(printf %04X "$2")" -v state="$state" '
        { split($2, at, ":") } at[2] == port && $4 == state { found = 1 } END { exit !found }'
}
web_ports_taken() { is_taken tcp "$http_port" || is_taken tcp "$https_port"; }
look_at_ports() {
    for port in tcp:7879 tcp:7880 tcp:7881 udp:7882 udp:3478; do
        ! is_taken "${port%:*}" "${port#*:}" ||
            missing "Another program uses port ${port#*:} (${port%:*}), which Null9 needs. To see which one, type:" \
                "sudo ss -Hlnp --${port%:*} 'sport = :${port#*:}'"
    done
}

look_around() {
    [ "$(uname -s)" = Linux ] || fail "a server needs Linux. What you need: $guide#what-you-need"
    [ "$(uname -m)" = x86_64 ] ||
        fail "there is no finished server for this kind of processor ($(uname -m)). On 64-bit ARM, build it yourself: $guide#build-it-yourself"
    for tool in awk base64 curl df getent grep sed sha256sum sort tar; do
        command -v "$tool" > /dev/null || missing "The program $tool is missing. Install it with your system's package tool:" "$tool"
    done
    look_at_docker
    if [ "$problems" = 0 ]; then
        look_for_server
        if [ "$ours" = false ]; then
            parent=$folder
            while [ ! -d "$parent" ]; do parent=$(dirname "$parent"); done
            [ -w "$parent" ] || missing "You may not write to $parent. Run this as root, such as with:" "sudo sh install.sh"
            look_at_space "$parent"
            look_at_space "$(docker info --format '{{.DockerRootDir}}')"
            look_at_ports
        fi
    fi
    [ "$problems" = 0 ] || fail "do what is above, then run this again. Nothing was changed."
}

# --- The questions ---

# What was typed when this ran before.
saved() { sed -n "s/^$1=//p" "$folder/setting-up/answers" 2> /dev/null || true; }
# Shows $1. Enter takes $2. Arrow keys and the like leave signs that nobody sees, so those go.
ask() {
    printf '%s%s: ' "$1" "${2:+ [$2]}"
    IFS= read -r answer ||
        fail "this has to ask a few questions, so download it first, and then run it in a terminal: $guide#set-it-up-with-one-command"
    answer=$(printf %s "$answer" | tr -d '[:cntrl:]')
    [ -n "$answer" ] || answer=$2
}
ask_yes() {
    while :; do
        ask "$1" "$2"
        case $answer in
            [Yy] | [Yy][Ee][Ss]) answer=yes && return ;;
            [Nn] | [Nn][Oo]) answer=no && return ;;
        esac
        echo "Type yes or no."
    done
}
# At most $3 characters, and "-" for nothing.
ask_text() {
    while :; do
        ask "$1" "$2"
        [ "$answer" != - ] || answer=
        [ "$(printf %s "$answer" | wc -m)" -gt "$3" ] || return 0
        echo "That is longer than $3 characters."
    done
}

kind() {
    case $1 in
        127.* | 0.* | 169.254.* | 22[4-9].* | 2[3-5][0-9].*) echo none ;;
        10.* | 192.168.* | 172.1[6-9].* | 172.2[0-9].* | 172.3[01].*) echo private ;;
        100.6[4-9].* | 100.[7-9][0-9].* | 100.1[01][0-9].* | 100.12[0-7].*) echo shared ;;
        *) echo public ;;
    esac
}
own_addresses() { ip -4 -o addr 2> /dev/null | awk '{ sub("/.*", "", $4); print $4 }'; }
# Whether the address that the domain leads to can be this machine.
is_here() {
    public=
    case $domain:$(kind "$address") in
        localhost:*) return 0 ;;
        *:none)
            echo "$domain leads to $address, which no other machine can reach. Correct its DNS record, then press Enter."
            return 1
            ;;
        *.ts.net:shared) return 0 ;;
        *:shared)
            echo "$domain leads to $address. Internet providers share such addresses between customers, so"
            echo "nobody outside can reach it. Ask yours for a public IPv4 address, or read $guide#reach-it-over-tailscale"
            return 1
            ;;
        *:private)
            echo "$domain leads to $address here, so only people on your own network could call."
            while :; do
                ask "For others, type your public IPv4 address. Press Enter for only your network" "$(saved public)"
                [ -n "$answer" ] || return 0
                if echo "$answer" | grep -Eqx '([0-9]{1,3}\.){3}[0-9]{1,3}' && [ "$(kind "$answer")" = public ]; then
                    public=$answer
                    return 0
                fi
                echo "That is not a public IPv4 address, such as 203.0.113.7."
            done
            ;;
    esac
    mine=
    for own in $(own_addresses); do
        if [ "$own" = "$address" ]; then
            echo "$domain leads to this machine."
            return 0
        fi
        [ "$(kind "$own")" != public ] || mine=$own
    done
    if [ -n "$mine" ]; then
        echo "$domain leads to $address, but this machine has $mine. Correct its DNS record, if that is wrong."
        ask_yes "Go on with $address?" no
        [ "$answer" = yes ]
        return
    fi
    echo "$domain leads to $address. That has to be your router's address on the internet."
}
ask_domain() {
    echo
    echo "1 of 5. The name that people type to reach your server, such as voice.example.org. It has to"
    echo "be yours, and lead to this machine's public address."
    domain=$(saved domain)
    while :; do
        ask "Name" "$domain"
        domain=$(echo "$answer" | tr '[:upper:]' '[:lower:]' | sed 's|^https*://||; s|/*$||; s|^ *||; s| *$||')
        case $domain in
            '' | *[!a-z0-9.-]* | .* | -*)
                echo "That is not a name such as voice.example.org."
                domain=
                continue
                ;;
        esac
        address=$(getent ahostsv4 "$domain" | awk 'NR == 1 { print $1 }')
        if [ -z "$address" ]; then
            echo "$domain leads nowhere yet. Where you got the name, add a DNS record of the type A for it, with"
            echo "this machine's public IPv4 address. That can take a few minutes. Then press Enter."
        elif is_here; then
            return
        fi
    done
}
ask_proxy() {
    port=$(saved port)
    usual=no
    if [ -n "$port" ] || { [ "$ours" = false ] && web_ports_taken; }; then usual=yes; fi
    echo
    echo "2 of 5. Does this machine already have a web proxy, such as Nginx Proxy Manager, Traefik or Caddy?"
    echo "Then that one gets the certificate and passes Null9 on. Without one, Null9 does it by itself."
    if [ "$ours" = false ] && web_ports_taken; then
        echo "Something here uses port $http_port or $https_port already, which looks like one."
    fi
    while :; do
        ask_yes "Is there a web proxy?" "$usual"
        if [ "$answer" = no ]; then
            port=
            if [ "$ours" = true ] || ! web_ports_taken; then return 0; fi
            echo "Null9 then needs ports $http_port and $https_port, and another program has them. To see which one, type this in"
            echo "another window: sudo ss -Hltnp '( sport = :$http_port or sport = :$https_port )'"
            echo "Stop that program, or answer yes."
            continue
        fi
        port=${port:-8480}
        while :; do
            ask "A free port, on which your proxy finds Null9" "$port"
            case $answer in
                0* | *[!0-9]* | ??????*) echo "That is not a port number, such as 8480." && continue ;;
                7879 | 788[01]) echo "Null9 needs port $answer itself. Take another one." && continue ;;
            esac
            if [ "$answer" -gt 65535 ]; then
                echo "That is not a port number, such as 8480."
            elif [ "$ours" = false ] && is_taken tcp "$answer"; then
                echo "Another program uses port $answer. Take another one."
            else
                port=$answer
                return
            fi
        done
    done
}
ask_rest() {
    echo
    echo "3 of 5. The app shows people who runs this server before they make an account. Anyone on the internet"
    echo "can read both answers, so use an address made for this. Press Enter to leave one out."
    [ -z "$(saved name)$(saved contact)" ] || echo "To take out an answer from last time, type -."
    ask_text "Your name, or your group's" "$(saved name)" 60
    name=$answer
    ask_text "How people can reach you, such as an email address" "$(saved contact)" 200
    contact=$answer

    echo
    echo "4 of 5. A backup each night keeps messages and files if something breaks. They stay on this machine for"
    echo "up to 4 weeks, also what people deleted."
    ask_yes "Make a backup each night?" "$(saved backups | grep . || echo yes)"
    backups=$answer

    echo
    echo "5 of 5. You can update the server with a button in the app. That needs a small helper, which has full"
    echo "control of this machine and installs only what Null9 signed."
    if [ "$channel" = test ]; then
        echo "The key for test versions is kept at GitHub. Someone who breaks into Null9's GitHub account could take"
        echo "over this machine when you press the button. Without the helper, you update with a few commands."
    fi
    ask_yes "Allow updates from the app?" "$(saved updates | grep . || echo no)"
    updates=$answer
}
save_answers() {
    mkdir -p "$folder/setting-up"
    chmod 700 "$folder/setting-up"
    cat > "$folder/setting-up/new" << END
domain=$domain
public=$public
port=$port
name=$name
contact=$contact
backups=$backups
updates=$updates
END
    mv "$folder/setting-up/new" "$folder/setting-up/answers"
}

# --- Getting Null9 ---

# Address, file and the most bytes. What arrives counts for nothing until it is checked, so a
# download that was cut short is found then.
get() {
    curl -q -fsSL --proto "$protocol" --retry 3 --connect-timeout 20 "$1" 2> "$work/problem" | head -c "$3" > "$2"
    [ -s "$2" ]
}
is_sum() { echo "$1  $2" | sha256sum -c --status 2> /dev/null; }
# The versions of our kind, newest first.
versions() {
    number='(0|[1-9][0-9]{0,4})'
    last=
    [ "$channel" = stable ] || last='-test\.([1-9][0-9]{0,4})'
    grep -o '"tag_name": *"[^"]*"' "$work/releases" | sed 's/"$//; s/.*"//' |
        sed -nE "s/^$number\.$number\.$number$last\$/\1 \2 \3 ${last:+\\4} &/p" |
        sort -k1,1nr -k2,2nr -k3,3nr -k4,4nr | head -n 10 | sed 's/.* //'
}
# Whether the list is signed with a key that counts for this kind of version.
is_signed() {
    # Only the kind of signature that the app takes too.
    [ "$(sed -n 2p "$work/$list.minisig" | base64 -d 2> /dev/null | head -c 2)" = ED ] || return 1
    keys="$main_signer $backup_signer $replaced_signer"
    [ "$channel" = stable ] || keys=$test_signer
    for key in $keys; do
        ! "$work/minisign" -V -q -H -P "$key" -m "$work/$list" -x "$work/$list.minisig" > /dev/null 2>&1 || return 0
    done
    return 1
}
# The size and the hash of the server in the list of version $1. The list has to be exactly as
# release/sign.py writes it, and name this version, so that an old one can't pass for a new one.
entry() {
    tr -d ' \n' < "$work/$list" | grep -E "^\{\"format\":1,\"version\":\"$(echo "$1" | sed 's/\./\\./g')\",\"files\":\[" |
        grep -Eo "\{\"system\":\"server-linux-x64\",\"name\":\"$archive\",\"size\":[1-9][0-9]{0,9},\"sha256\":\"[0-9a-f]{64}\"\}" |
        sed 's/.*"size":\([0-9]*\),"sha256":"\([0-9a-f]*\)".*/\1 \2/'
}
label() { docker image inspect --format '{{index .Config.Labels "org.opencontainers.image.version"}}' "$1" 2> /dev/null; }

fetch() {
    work=$folder/setting-up/work
    rm -rf "$work"
    mkdir "$work"
    step "Getting the program that checks signatures."
    get "$minisign" "$work/minisign.tar.gz" 10000000 || fail "could not get $minisign. $(cat "$work/problem")"
    is_sum "$minisign_sum" "$work/minisign.tar.gz" || fail "$minisign is not the file that it should be. Nothing of it was used."
    tar -xzf "$work/minisign.tar.gz" -C "$work" --strip-components 2 --no-same-owner minisign-linux/x86_64/minisign 2> /dev/null

    step "Looking for the newest version."
    get "$releases" "$work/releases" 20000000 || fail "could not get the list of versions from GitHub. $(cat "$work/problem")"
    version=
    found=
    for tag in $(versions); do
        get "$downloads/$tag/$list" "$work/$list" 100000 || continue
        get "$downloads/$tag/$list.minisig" "$work/$list.minisig" 10000 || continue
        if is_signed && found=$(entry "$tag") && [ -n "$found" ]; then
            version=$tag
            break
        fi
        echo "Passed over $tag, because Null9's signature for it is missing or wrong." >&2
    done
    [ -n "$version" ] || fail "there is no version with Null9's signature. Nothing was installed."
    size=${found% *}
    [ "$size" -le "$most" ] || fail "the server of $version is too large. Nothing was installed."
    echo "Getting Null9 $version, $((size / 1000000)) MB."
    get "$downloads/$version/$archive" "$work/$archive" "$size" || fail "could not get $version. Run this again. $(cat "$work/problem")"
    is_sum "${found#* }" "$work/$archive" ||
        fail "the download of $version is not what Null9 signed. Nothing of it was unpacked. If that happens again, tell us."
    echo "Its signature is right."

    # From here on, the content is what we signed.
    mkdir "$work/new"
    tar -xzf "$work/$archive" -C "$work/new" --strip-components 1 --no-same-owner
    if [ ! -d "$work/new/first" ]; then
        # That guide starts with an empty folder.
        rm -rf "$folder/setting-up"
        rmdir "$folder"
        fail "$version is from before this command, and can't be set up with it. Build it yourself: $guide#build-it-yourself"
    fi
    docker load -q -i "$work/new/image.tar" > /dev/null
    [ "$(label "null9-server:$version")" = "$version" ] || fail "the server in $version says that it is another version"
    docker tag "null9-server:$version" "$project-server:latest"
    docker image rm "null9-server:$version" > /dev/null
    mkdir -p "$folder/deploy"
    cp -R "$work/new/first/." "$folder/"
    cp -R "$work/new/deploy/." "$folder/deploy/"
    sync
    # Without this, all of the above is done again. Nothing was started until here.
    echo "$version" > "$folder/setting-up/new"
    mv "$folder/setting-up/new" "$folder/setting-up/version"
    rm -rf "$work"
}

# --- Starting it ---

# Quoted as setup.sh does it, so that Docker Compose reads back exactly what was typed.
write_settings() {
    touch settings.env
    grep -Ev '^NULL9_HOST_(NAME|CONTACT)=' settings.env > ../setting-up/settings || true
    for pair in "NULL9_HOST_NAME=$name" "NULL9_HOST_CONTACT=$contact"; do
        [ -z "${pair#*=}" ] || printf '%s="%s"\n' "${pair%%=*}" "$(printf %s "${pair#*=}" | sed 's/[\\"$]/\\&/g')"
    done >> ../setting-up/settings
    cat ../setting-up/settings > settings.env
}
warnings=
warn() {
    warnings=yes
    printf '\nNote: %s\n' "$1"
}
start() {
    step "Making the keys."
    write_settings
    set -- "$domain" ${public:+"$public"}
    [ -z "$port" ] || set -- --proxy-port "$port" "$@"
    # It shows the setup code too, which comes at the end here.
    ./setup.sh "$@" < /dev/null > ../setting-up/log || fail "setup.sh stopped. Run this again once that is solved."

    step "Starting Null9. This gets a few more parts and can take some minutes."
    touch ../setting-up/started
    docker compose up -d --no-build --quiet-pull --wait --wait-timeout 600 < /dev/null > ../setting-up/log 2>&1 || {
        tail -n 20 ../setting-up/log >&2
        fail "not every part started. To see why, type: cd '$folder/deploy' && docker compose logs --tail 20. Then run this again."
    }
    if [ "$backups" = yes ]; then
        ./backups.sh on < /dev/null > ../setting-up/log 2>&1 ||
            warn "the nightly backups could not be turned on. Try it again: cd '$folder/deploy' && ./backups.sh on"
    fi
    if [ "$updates" = yes ]; then
        step "Building the helper for updates."
        kind=
        [ "$channel" = stable ] || kind=--test-versions
        NULL9_PROJECT=$project ./app-updates.sh on $kind < /dev/null > ../setting-up/log 2>&1 || {
            tail -n 5 ../setting-up/log >&2
            warn "updates from the app could not be turned on. Try it again: cd '$folder/deploy' && ./app-updates.sh on $kind"
        }
    fi
}

# The page that Null9 shows to browsers, from this machine.
shows_page() { curl -q -s --noproxy '*' --max-time 10 "$@" 2> /dev/null | grep -q 'This is a Null9 server\.'; }
has_answer() {
    curl -q -s --noproxy '*' --max-time 5 -o /dev/null http://127.0.0.1:7880/ || return 1
    if [ -n "$port" ]; then
        shows_page "http://127.0.0.1:$port/"
    else
        shows_page --resolve "$domain:$https_port:127.0.0.1" "https://$domain:$https_port/"
    fi
}
check() {
    step "Checking it. Getting a certificate can take a minute."
    tries=0
    until has_answer; do
        tries=$((tries + 1))
        if [ "$tries" -ge 30 ]; then
            warn "Null9 runs, but does not answer yet as it should."
            if [ -n "$port" ]; then
                echo "Its web part says why: cd '$folder/deploy' && docker compose logs --tail 20 caddy"
            else
                echo "Most often it has no certificate, because ports 80 and 443 don't reach this machine from the"
                echo "internet. Open them as below. Null9 tries again by itself."
            fi
            break
        fi
        sleep 3
    done
    # Knows many more things that can be wrong. Behind a web proxy it finds one for sure, as nobody has
    # told the proxy yet.
    if [ -z "$port" ] && [ -x check.sh ]; then ./check.sh < /dev/null || warnings=yes; fi
}

finish() {
    here=$(ip -4 route get 192.0.2.1 2> /dev/null | sed -n 's/.* src \([0-9.]*\).*/\1/p')
    here=${here:-"this machine's own address"}
    # With this gone, another run finds a server and changes nothing.
    rm -rf ../setting-up
    echo
    echo "------------------------------------------------------------"
    echo "Null9 $version runs, in $folder/deploy."
    [ -z "$warnings" ] || echo "Look at the notes above, too."
    if [ -n "$port" ]; then
        echo
        echo "Now tell your web proxy about it. In Nginx Proxy Manager, add a proxy host:"
        echo
        echo "    Domain name                                $domain"
        echo "    Scheme, address and port                   http, $here, $port"
        echo "    Websockets Support                         On"
        echo "    Block Common Exploits and Cache Assets     Off"
        echo "    SSL                                        Request a new certificate, and turn on Force SSL"
        echo "    Custom Nginx configuration                 access_log off; proxy_read_timeout 20m;"
        echo
        echo "Other proxies need the same: $guide#if-the-machine-already-has-a-web-proxy"
        echo
        echo "After that, see whether all is well: cd '$folder/deploy' && ./check.sh"
        ports="TCP 7881, UDP 7882 and UDP 3478"
    else
        ports="TCP 80, 443 and 7881, and UDP 7882 and 3478"
    fi
    echo
    echo "Your firewall has to let in $ports. A home router has to"
    echo "forward them to $here."
    echo
    echo "Then open the Null9 app and join $domain with the username and password that you want. It"
    echo "asks for this setup code, to make the first account:"
    echo
    echo "    $(cat secrets/setup-code)"
    echo
    echo "Keep it to yourself: whoever uses it first controls the server."
    echo "Also keep a copy of $folder/deploy/secrets/two-factor-key somewhere"
    echo "private, such as a password manager. Backups leave it out."
}

# All in here, so that a download that was cut short does nothing.
main() {
    [ $# -eq 0 ] || fail "this takes nothing after its name. It asks for what it needs."
    umask 022
    folder=$(pwd -P)/null9
    if is_unraid && [ -d /mnt/user/appdata ]; then folder=/mnt/user/appdata/null9; fi
    look_around

    echo "This sets up a Null9 server in $folder."
    if [ "$channel" = test ]; then
        echo "There is no stable version yet, so it takes the newest test version. Those have faults, and are less"
        echo "protected: the key that signs them is kept at GitHub, not offline."
    fi
    if [ -d "$folder/setting-up" ]; then
        echo "It was not finished last time, so it goes on from there. Press Enter to keep an answer."
    else
        echo "It asks five questions first. Press Enter to take the answer in brackets."
    fi
    ask_domain
    ask_proxy
    ask_rest
    save_answers
    version=$(cat "$folder/setting-up/version" 2> /dev/null || true)
    if [ -z "$version" ] || ! docker image inspect "$project-server:latest" > /dev/null 2>&1; then fetch; fi
    cd "$folder/deploy"
    start
    check
    finish
}
main "$@"
