#!/bin/sh
# Prepares this machine to run a Null9 server. Safe to run again: it keeps the
# existing keys.
set -eu

fail() {
    echo "Error: $1" >&2
    exit 1
}

proxy_port=
if [ "${1:-}" = --proxy-port ] && [ $# -ge 2 ]; then
    proxy_port=$2
    case $proxy_port in
        '' | 0* | *[!0-9]* | ??????*) fail "'$proxy_port' is not a port number, such as 8480" ;;
    esac
    [ "$proxy_port" -le 65535 ] || fail "'$proxy_port' is not a port number, such as 8480"
    shift 2
fi
if [ $# -lt 1 ] || [ $# -gt 2 ]; then
    echo "Usage: $0 [--proxy-port <port>] <domain> [public IPv4 address]" >&2
    echo "Use --proxy-port when another web proxy on this machine already has ports 80 and 443." >&2
    exit 2
fi

domain=$1
again="$0 ${proxy_port:+--proxy-port $proxy_port }$domain <address>"
case $domain in
    '' | *[!A-Za-z0-9.-]*) fail "'$domain' is not a domain name, such as voice.example.org" ;;
esac

ip=${2:-}
if [ -z "$ip" ]; then
    ip=$(getent ahostsv4 "$domain" | awk 'NR == 1 { print $1 }')
    [ -n "$ip" ] || fail "$domain has no IPv4 address yet. Add a DNS A record that points to this server."
fi
echo "$ip" | awk -F. '
    !/^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/ { exit 1 }
    { for (i = 1; i <= 4; i++) if ($i > 255 || $i ~ /^0./) exit 1 }
' || fail "'$ip' is not an IPv4 address"
case $domain:$ip in
    localhost:127.*) ;;
    *:0.* | *:127.* | *:169.254.* | *:22[4-9].* | *:2[3-5][0-9].*)
        fail "other machines can't reach $ip. Give this server's public address: $again"
        ;;
esac
case $domain:$ip in
    # Tailscale uses the same addresses, and here it is meant.
    *.ts.net:100.*) ;;
    # Internet providers share 100.64.0.0 to 100.127.255.255 between customers.
    *:100.6[4-9].* | *:100.[7-9][0-9].* | *:100.1[01][0-9].* | *:100.12[0-7].* | \
    *:10.* | *:192.168.* | *:172.1[6-9].* | *:172.2[0-9].* | *:172.3[01].*)
        echo "Warning: $ip is not a public address, so only people on the same network can call." >&2
        echo "For others, give the public address as well: $again" >&2
        ;;
esac

compose=$(docker compose version --short 2>/dev/null) ||
    fail "Docker with the Compose plugin is not installed"
# Older versions can't read compose.yaml, because settings.env in it is optional.
echo "${compose#v}" | awk -F. '{ exit !($1 > 2 || ($1 == 2 && $2 >= 24)) }' ||
    fail "Docker Compose $compose is too old. Null9 needs 2.24 or newer"

cd "$(dirname "$0")"
umask 077
# The folder of the server that this machine has already, if that is not this one. Someone who
# unpacked an update in the wrong folder has two.
elsewhere() {
    from=$(docker ps -a --filter "label=com.docker.compose.project=${COMPOSE_PROJECT_NAME:-null9}" \
        --filter label=com.docker.compose.service=server \
        --format '{{.Label "com.docker.compose.project.working_dir"}}' 2> /dev/null | head -n 1)
    if [ -z "$from" ] || [ ! -d "$from" ] || [ "$(cd "$from" && pwd -P)" = "$(pwd -P)" ]; then return 1; fi
}
is_new=true
[ ! -s secrets/livekit-keys.yaml ] || is_new=false
# New keys and passwords here would lock that server out of its own database.
if [ "$is_new" = true ] && elsewhere; then
    fail "this is not your server's folder. Your server is in $from. Go there first: cd $from"
fi
# People's security keys and the other machines go by this name.
if grep -qs '^NULL9_MACHINE_NAME=' spare/settings && ! grep -qsFx "NULL9_DOMAIN=$domain" .env; then
    fail "this server has a spare, or is one, so its name has to stay $(sed -n 's/^NULL9_DOMAIN=//p' .env)"
fi
mkdir -p secrets files update/request update/status nightly/status \
    games/players games/request games/running games/times
# Also without a spare. The modes are those of spare.sh, which may have made it as root.
if [ ! -d spare/takeover ]; then
    mkdir -p spare/takeover
    chmod 711 spare
    chmod 755 spare/takeover
fi
# The Null9 server looks through the outer ones and reads the inner ones, whoever made them.
chmod 755 update update/status games games/players games/running
random() { od -An -N "$1" -tx1 /dev/urandom | tr -d ' \n'; }
# Keys are renamed once complete, so that a run cut short can't leave half of one behind.
if [ ! -s secrets/livekit-keys.yaml ]; then
    echo "null9-$(random 6): $(random 32)" > secrets/new-keys
    mv secrets/new-keys secrets/livekit-keys.yaml
    echo "Created secrets/livekit-keys.yaml. Never share this file."
fi
# Signs what the server asks of the people in a call. A new one would end calls.
if [ ! -s secrets/call-signing-key ]; then
    random 32 > secrets/new-key
    mv secrets/new-key secrets/call-signing-key
    echo "Created secrets/call-signing-key. Never share this file."
fi
# Encrypts the keys of people's authenticator apps in the database. With a new one, those
# people need a recovery code to sign in.
if [ ! -s secrets/two-factor-key ]; then
    random 32 > secrets/new-key
    mv secrets/new-key secrets/two-factor-key
    echo "Created secrets/two-factor-key. Never share this file, and keep a copy of it."
fi
# Whoever has this can make the first account. Once there is one, it does nothing.
if [ ! -s secrets/setup-code ]; then
    random 10 | sed 's/..../&-/g; s/-$//' > secrets/new-code
    mv secrets/new-code secrets/setup-code
fi
# For the host's own AI. Empty until the host writes a key into it, as most need none.
[ -e secrets/ai-key ] || : > secrets/ai-key
# For signing in with your own login service. Empty, they do nothing.
for name in login-client-secret login-ca.pem; do
    [ -e "secrets/$name" ] || : > "secrets/$name"
done

# The Null9 server reads the same key and secret, from a file each.
keys=$(cat secrets/livekit-keys.yaml)
printf %s "${keys%%: *}" > secrets/livekit-api-key
printf %s "${keys#*: }" > secrets/livekit-api-secret

# Started with sudo, the servers would otherwise run as root.
if [ "$(id -u)" -eq 0 ]; then
    chown 65532:65532 secrets/*
    chown -R 65532:65532 files spare/takeover
    chown 65532:65532 update/request nightly nightly/status games/players games/request
fi
# The containers run as other users, and some systems make new files private.
chmod a+r Caddyfile invite.html livekit.yaml database-setup.sh backup.sh

owner=$(stat -c '%u:%g' secrets/livekit-keys.yaml)
# What backups.sh turned on stays on.
backups=$(grep -E '^(COMPOSE_PROFILES|NULL9_BACKUP_COPY)=' .env 2> /dev/null || true)
cat > .env <<EOF
NULL9_DOMAIN=$domain
NULL9_PUBLIC_IP=$ip
NULL9_USER=$owner
EOF
[ -z "$backups" ] || echo "$backups" >> .env
if ip -4 -o addr 2>/dev/null | grep -Eq ': tailscale[0-9]* .*inet '; then
    # Seconds for the media server to wait for it after the machine restarts.
    echo NULL9_WAIT_FOR_TAILSCALE=60 >> .env
    echo "Found Tailscale. Calls will work over it too."
fi
if [ -n "$proxy_port" ]; then
    cat >> .env <<EOF
NULL9_SITE=http://:$proxy_port
NULL9_PROXIES=private_ranges
NULL9_VISITORS=private_ranges
EOF
    echo "Point your web proxy for https://$domain at http://<this machine's address>:$proxy_port."
fi
# A server that moved is in that list by its name.
if [ -s spare/known/machines.json ] && ! grep -qs '^NULL9_MACHINE_NAME=' spare/settings; then
    sed "s|\(\"address\" *: *\"https://\)[^\"]*|\1$domain|g" spare/known/machines.json > spare/known/renamed
    cat spare/known/renamed > spare/known/machines.json
    rm spare/known/renamed
fi
# What spare.sh or move.sh turned on, if anything.
[ ! -s spare/settings ] || ./spare.sh settings >> .env

# What people see before they make an account. The answers go into the owner's own
# settings, which nothing else here changes.
has_setting() { grep -Eqs "^[[:space:]]*$1=." settings.env; }
# Quoted so that Docker Compose reads back exactly what was typed.
add_setting() {
    if [ -s settings.env ] && [ -n "$(tail -c 1 settings.env)" ]; then
        echo >> settings.env
    fi
    printf '%s="%s"\n' "$1" "$(printf %s "$2" | sed 's/[\\"$]/\\&/g')" >> settings.env
}
ask() {
    while true; do
        printf '%s: ' "$2"
        IFS= read -r answer || answer=
        [ "$(printf %s "$answer" | wc -m)" -gt "$3" ] || break
        echo "That is longer than $3 characters. Try again."
    done
    [ -z "$answer" ] || add_setting "$1" "$answer"
}
if [ -t 0 ] && ! has_setting NULL9_HOST_CONTACT; then
    echo
    echo "The app shows people who runs this server before they make an account."
    echo "Anyone on the internet can read both answers, so use an address made for this."
    echo "Press Enter to leave one out."
    has_setting NULL9_HOST_NAME || ask NULL9_HOST_NAME "Your name, or your group's" 60
    ask NULL9_HOST_CONTACT "How people can reach you, such as an email address" 200
    echo
fi
if ! has_setting NULL9_HOST_CONTACT; then
    echo "Note: nobody can see how to reach you. Set NULL9_HOST_CONTACT in deploy/settings.env."
fi

echo "Null9 will be at https://$domain, with calls on $ip."
echo "Start it with: docker compose up -d"
echo "A minute later, see whether all is well with: ./check.sh"
# An older server has its first account already.
if [ "$is_new" = true ]; then
    echo
    echo "Then open the Null9 app and join $domain with the username and password you"
    echo "want. It asks for this setup code, to make the first account:"
    echo
    echo "    $(cat secrets/setup-code)"
    echo
    echo "Keep it to yourself: whoever uses it first controls the server. It is also in"
    echo "deploy/secrets/setup-code."
fi
