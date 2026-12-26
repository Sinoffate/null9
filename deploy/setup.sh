#!/bin/sh
# Prepares this machine to run a Null9 server. Safe to run again: it keeps the
# existing keys.
set -eu

if [ $# -lt 1 ] || [ $# -gt 2 ]; then
    echo "Usage: $0 <domain> [public IPv4 address]" >&2
    exit 2
fi

fail() {
    echo "Error: $1" >&2
    exit 1
}

domain=$1
case $domain in
    '' | *[!A-Za-z0-9.-]*) fail "'$domain' is not a domain name, such as voice.example.org" ;;
esac

ip=${2:-}
if [ -z "$ip" ]; then
    ip=$(getent ahostsv4 "$domain" | awk 'NR == 1 { print $1 }')
    [ -n "$ip" ] || fail "$domain has no IPv4 address yet. Add a DNS A record that points to this server."
    case $domain:$ip in
        localhost:*) ;;
        *:127.*) fail "$domain points to this machine's loopback address. Give the public address as well: $0 $domain <address>" ;;
    esac
fi
echo "$ip" | awk -F. '
    !/^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/ { exit 1 }
    { for (i = 1; i <= 4; i++) if ($i > 255) exit 1 }
' || fail "'$ip' is not an IPv4 address"
case $ip in
    10.* | 192.168.* | 172.1[6-9].* | 172.2[0-9].* | 172.3[01].*)
        echo "Warning: $ip is a private address, so only people on the same network can call." >&2
        echo "For others, give the public address as well: $0 $domain <address>" >&2
        ;;
esac

docker compose version >/dev/null 2>&1 || fail "Docker with the Compose plugin is not installed"

cd "$(dirname "$0")"
umask 077
mkdir -p secrets
if [ ! -s secrets/livekit-keys.yaml ]; then
    random() { od -An -N "$1" -tx1 /dev/urandom | tr -d ' \n'; }
    echo "null9-$(random 6): $(random 32)" > secrets/livekit-keys.yaml
    echo "Created secrets/livekit-keys.yaml. Never share this file."
fi

# The Null9 server reads the same key and secret, from a file each.
keys=$(cat secrets/livekit-keys.yaml)
printf %s "${keys%%: *}" > secrets/livekit-api-key
printf %s "${keys#*: }" > secrets/livekit-api-secret

# Started with sudo, the servers would otherwise run as root.
[ "$(id -u)" -ne 0 ] || chown 65532:65532 secrets/livekit-*
# The containers run as other users, and some systems make new files private.
chmod a+r Caddyfile livekit.yaml database-setup.sh

owner=$(stat -c '%u:%g' secrets/livekit-keys.yaml)
cat > .env <<EOF
NULL9_DOMAIN=$domain
NULL9_PUBLIC_IP=$ip
NULL9_USER=$owner
EOF

echo "Null9 will be at https://$domain, with calls on $ip."
echo "Start it with: docker compose up -d"
