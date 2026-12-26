#!/bin/sh
# Starts a throwaway server on this machine and checks that accounts, a backup and
# a call work through it. It refuses to run where a server is already set up or running.
set -eu
cd "$(dirname "$0")"

lk_image=livekit/livekit-cli:v3.0.2@sha256:c9b4ac38e81d7eecb261ae7854e53750e1519e1d3f16239d56f4fadd25f8620c

if [ -e .env ] || [ -e secrets ]; then
    echo "Error: a server is already set up here. This test would replace it." >&2
    exit 1
fi
if [ -n "$(docker ps -q --filter label=com.docker.compose.project=null9)" ]; then
    echo "Error: a Null9 server is running on this machine. Stop it first." >&2
    exit 1
fi
# A name of its own, so that cleaning up can never touch a real server.
export COMPOSE_PROJECT_NAME=null9-test
# Other programs often hold 80 and 443, as they do on some GitHub runners.
export NULL9_HTTP_PORT=18080 NULL9_HTTPS_PORT=18443
site=localhost:$NULL9_HTTPS_PORT

if command -v ss >/dev/null; then
    busy=$(ss -Hlntup "( sport = :$NULL9_HTTP_PORT or sport = :$NULL9_HTTPS_PORT or sport = :7879 or sport = :7880 or sport = :7881 or sport = :7882 )")
    if [ -n "$busy" ]; then
        printf 'Error: another program is using a port this test needs:\n%s\n' "$busy" >&2
        exit 1
    fi
fi

work=$(mktemp -d)
passed=false
clean_up() {
    [ "$passed" = true ] || docker compose logs --tail 100 >&2 || true
    docker compose down --volumes --rmi local >/dev/null 2>&1 || true
    rm -rf .env secrets "$work"
}
trap clean_up EXIT
trap 'exit 1' INT TERM

expect() {
    what=$1 want=$2 url=$3
    got=$(curl -s --cacert "$work/ca.crt" -o /dev/null -w '%{http_code}' "$url" || true)
    if [ "$got" != "$want" ]; then
        echo "FAIL: $what: expected status $want, got $got" >&2
        exit 1
    fi
    echo "ok: $what"
}

# Calls the Null9 server and prints the first text field of that name in the answer.
api() {
    method=$1 path=$2 field=$3 body=$4
    answer=$(curl -s --fail-with-body --cacert "$work/ca.crt" -X "$method" \
        -H "Authorization: Bearer ${session:-}" -H 'Content-Type: application/json' \
        -d "$body" "https://$site/api/v1$path") || {
        echo "FAIL: $method $path: $answer" >&2
        exit 1
    }
    printf %s "$answer" | grep -o "\"$field\":\"[^\"]*\"" | head -n 1 | cut -d '"' -f 4
}

./setup.sh localhost >/dev/null
docker compose up -d --build --quiet-pull --wait --wait-timeout 120

# "localhost" gets a certificate from Caddy's own test authority.
tries=0
until docker compose cp caddy:/data/caddy/pki/authorities/local/root.crt "$work/ca.crt" >/dev/null 2>&1 &&
    curl -s --cacert "$work/ca.crt" -o /dev/null "https://$site/" &&
    curl -s -o /dev/null http://127.0.0.1:7880/; do
    tries=$((tries + 1))
    [ "$tries" -lt 30 ] || { echo "FAIL: the server did not start in 30 seconds" >&2; exit 1; }
    sleep 1
done
echo "ok: starts with HTTPS"

expect "the admin API is not public" 404 "https://$site/twirp/livekit.RoomService/ListRooms"
expect "joining needs a token" 401 "https://$site/rtc/validate?access_token=not-a-token"

keys_before=$(cat secrets/livekit-keys.yaml)
./setup.sh localhost >/dev/null
[ "$keys_before" = "$(cat secrets/livekit-keys.yaml)" ] || { echo "FAIL: setup.sh replaced the keys" >&2; exit 1; }
echo "ok: running setup again keeps the keys"

password=$(od -An -N 16 -tx1 /dev/urandom | tr -d ' \n')
echo "$password" | docker compose exec -T server /null9-server create-admin tester
session=$(api POST /sign-in token "{\"username\":\"tester\",\"password\":\"$password\"}")
server=$(api POST /servers id '{"name":"Test"}')
channel=$(api POST "/servers/$server/channels" id '{"name":"lobby"}')
call=$(api POST "/channels/$channel/call" token '{}')
expect "a member's call token is accepted" 200 "https://$site/rtc/validate?access_token=$call"

# The same commands as in docs/self-hosting.md.
docker compose exec -T database pg_dump -U null9 -Fc null9 > "$work/backup"
api PATCH "/servers/$server" name '{"name":"Changed after the backup"}' >/dev/null
docker compose stop server 2>/dev/null
docker compose exec -T database pg_restore -U null9 -d null9 --clean --if-exists --single-transaction < "$work/backup"
docker compose up -d --wait server 2>/dev/null
if [ "$(api GET /servers name '')" != Test ]; then
    echo "FAIL: restoring the backup did not bring the old name back" >&2
    exit 1
fi
echo "ok: a backup can be restored"

if docker compose logs 2>&1 | grep -qF -e "$session" -e "$call" -e "$password"; then
    echo "FAIL: a token or password is in the logs" >&2
    exit 1
fi
echo "ok: no token or password in the logs"

printf 'LIVEKIT_API_KEY=%s\nLIVEKIT_API_SECRET=%s\n' "${keys_before%%: *}" "${keys_before#*: }" > "$work/lk.env"
docker run --rm --network host --env-file "$work/lk.env" -e LIVEKIT_LEGACY_AUTH=1 \
    -e SSL_CERT_FILE=/ca.crt -v "$work/ca.crt:/ca.crt:ro" "$lk_image" \
    perf load-test --yes --url "wss://$site" --room test --duration 10s \
    --audio-publishers 2 --subscribers 2 > "$work/call.txt" 2>&1 || { cat "$work/call.txt" >&2; exit 1; }
cat "$work/call.txt"
# The load tester exits with 0 even when nobody could join, so read its totals.
if ! grep -Eq 'Total +│ 4/4 +│ [1-9][0-9.]*[kmg]?bps .*│ 0 +│$' "$work/call.txt"; then
    echo "FAIL: not every listener heard every speaker" >&2
    exit 1
fi
echo "ok: two listeners hear two speakers"
passed=true
