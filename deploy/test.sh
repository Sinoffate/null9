#!/bin/sh
# Starts a throwaway server on this machine and checks that accounts, a backup and
# a call work through it. It refuses to run where a server is already set up or running.
set -eu
cd "$(dirname "$0")"

lk_server=$(sed -n 's/^ *image: \(livekit.*\)/\1/p' compose.yaml)
lk_image=livekit/livekit-cli:v3.0.2@sha256:c9b4ac38e81d7eecb261ae7854e53750e1519e1d3f16239d56f4fadd25f8620c

if [ -e .env ] || [ -e secrets ] || [ -e files ] || [ -e nightly ] || [ -e spare ] || [ -e settings.env ] ||
    [ -e game-servers.conf ]; then
    echo "Error: a server is already set up here. This test would replace it." >&2
    exit 1
fi
if [ -n "$(docker ps -q --filter label=com.docker.compose.project=null9)" ]; then
    echo "Error: a Null9 server is running on this machine. Stop it first." >&2
    exit 1
fi
# A name of its own, so that cleaning up can never touch a real server.
export COMPOSE_PROJECT_NAME=null9-test NULL9_PROJECT=null9-test
# Other programs often hold 80 and 443, as they do on some GitHub runners.
export NULL9_HTTP_PORT=18080 NULL9_HTTPS_PORT=18443
proxy_port=18480
site=localhost:$NULL9_HTTPS_PORT

if command -v ss >/dev/null; then
    busy=$(ss -Hlntup "( sport = :$NULL9_HTTP_PORT or sport = :$NULL9_HTTPS_PORT or sport = :$proxy_port or sport = :3478 or sport = :7879 or sport = :7880 or sport = :7881 or sport = :7882 )")
    if [ -n "$busy" ]; then
        printf 'Error: another program is using a port this test needs:\n%s\n' "$busy" >&2
        exit 1
    fi
fi

work=$(mktemp -d)
passed=false
clean_up() {
    [ "$passed" = true ] || docker compose logs --tail 100 >&2 || true
    ./game-servers.sh off >/dev/null 2>&1 || true
    [ -z "${games:-}" ] || kill "$games" || true
    for one in null9-test-game null9-test-game-2 null9-test-forger 90210731 090210731; do
        docker rm -f "$one" >/dev/null 2>&1 || true
    done
    docker image rm null9-test-game-servers-restart >/dev/null 2>&1 || true
    docker compose down --volumes --rmi local >/dev/null 2>&1 || true
    twins del || true
    rm -rf .env secrets files nightly spare settings.env games game-servers.conf "$work"
}
# Two network interfaces with one address, which nothing else uses.
twins() {
    # shellcheck disable=SC2016
    docker run --rm --network host --cap-add NET_ADMIN --entrypoint sh "$lk_server" -c '
        for name in null9-twin-a null9-twin-b; do
            ip link "$0" "$name" type bridge || exit 1
            [ "$0" = del ] || { ip addr add 192.0.2.10/32 dev "$name" && ip link set "$name" up; } || exit 1
        done' "$1" 2>/dev/null
}
trap clean_up EXIT
trap 'exit 1' INT TERM

expect() {
    what=$1 want=$2 url=$3 bearer=${4:-}
    got=$(curl -s --cacert "$work/ca.crt" -o /dev/null -w '%{http_code}' ${bearer:+-H "Authorization: Bearer $bearer"} "$url" || true)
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

sign_in() {
    session=$(api POST /sign-in token "{\"username\":\"tester\",\"password\":\"$password\"}")
}

expect_name() {
    name=$(api GET /servers name '')
    if [ "$name" != "$2" ]; then
        echo "FAIL: $1: expected the name '$2', got '$name'" >&2
        exit 1
    fi
    echo "ok: $1"
}

# Stands in for Docker, to answer with a version of Compose.
mkdir "$work/bin"
cat > "$work/bin/docker" <<'EOF'
#!/bin/sh
echo "$COMPOSE_VERSION"
EOF
chmod +x "$work/bin/docker"
setup_with() {
    COMPOSE_VERSION=$1 PATH="$work/bin:$PATH" ./setup.sh voice.example.org 203.0.113.5 2>&1
}
for version in 1.29.2 2.9.0 v2.23.3; do
    if ! setup_with "$version" | grep -q 'too old' || [ -e .env ]; then
        echo "FAIL: setup.sh accepted Compose $version" >&2
        exit 1
    fi
done
for version in 2.24.0 v2.24.6-desktop.1 2.40.3+ds1 5.0.0; do
    setup_with "$version" >/dev/null || { echo "FAIL: setup.sh refused Compose $version" >&2; exit 1; }
done
rm .env
echo "ok: setup refuses a Docker Compose that is too old"

for address in 0.0.0.0 127.0.0.1 169.254.1.1 224.0.0.1 255.255.255.255 999.1.1.1 010.1.1.1; do
    if ./setup.sh voice.example.org "$address" >/dev/null 2>&1 || [ -e .env ]; then
        echo "FAIL: setup.sh accepted $address as the public address" >&2
        exit 1
    fi
done
echo "ok: setup refuses addresses that can't work"

for address in 10.0.0.1 100.64.0.1 100.99.0.1 100.127.255.254 172.16.0.1 192.168.1.1; do
    if ! ./setup.sh voice.example.org "$address" 2>&1 >/dev/null | grep -q '^Warning'; then
        echo "FAIL: setup.sh gave no warning about $address" >&2
        exit 1
    fi
done
for address in 100.63.0.1 100.128.0.1 172.32.0.1 203.0.113.5; do
    if ! warnings=$(./setup.sh voice.example.org "$address" 2>&1 >/dev/null) || [ -n "$warnings" ]; then
        echo "FAIL: setup.sh complained about $address: $warnings" >&2
        exit 1
    fi
done
if [ -n "$(./setup.sh machine.example.ts.net 100.99.0.5 2>&1 >/dev/null)" ]; then
    echo "FAIL: setup.sh warned about a Tailscale address for a Tailscale name" >&2
    exit 1
fi
echo "ok: setup warns about addresses that only work nearby"

first=$(./setup.sh localhost < /dev/null)
if ! echo "$first" | grep -q NULL9_HOST_CONTACT || [ -e settings.env ]; then
    echo "FAIL: setup.sh did not say that a contact is missing" >&2
    exit 1
fi
# "script" gives it a terminal, so that it asks. Nothing in an answer may run or get lost.
name="The \$HOME team"
contact="a'b\"\$(id)#\\ <x@example.org>"
printf '# mine\nNULL9_YOUNGEST_AGE=18' > settings.env
printf '%s\n' "$name" "$contact" | script -qec "./setup.sh localhost" /dev/null >/dev/null
answers=$(cat settings.env)
if ./setup.sh localhost < /dev/null | grep -q NULL9_HOST_CONTACT || [ "$answers" != "$(cat settings.env)" ]; then
    echo "FAIL: setup.sh did not keep the answers" >&2
    exit 1
fi
# Unraid can give a second interface the machine's own address. The media server must still
# start.
docker pull -q "$lk_server" >/dev/null
twins add || { echo "FAIL: could not add two interfaces with one address" >&2; exit 1; }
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
echo "ok: starts with HTTPS, also when two network interfaces have the same address"

# Whether check.sh finds all in order. The machine of this test may have little room, which it says too.
check_setup() {
    checked=$(CURL_CA_BUNDLE="$work/ca.crt" ./check.sh) ||
        { echo "FAIL: check.sh finds something broken: $checked" >&2; exit 1; }
    for line in "All parts of Null9 run" "Null9 listens on the ports $1, 7881, 7882, 3478, 7880 and 7879."; do
        echo "$checked" | grep -qF "$line" || { echo "FAIL: check.sh does not say '$line': $checked" >&2; exit 1; }
    done
    if echo "$checked" | grep -qF -f secrets/livekit-api-key -f secrets/livekit-api-secret -f secrets/setup-code \
        -f secrets/call-signing-key -f secrets/two-factor-key; then
        echo "FAIL: check.sh shows a key" >&2
        exit 1
    fi
}
check_setup "$NULL9_HTTP_PORT, $NULL9_HTTPS_PORT"
echo "$checked" | grep -q 'The certificate ends in less than a day' ||
    { echo "FAIL: check.sh does not see the certificate: $checked" >&2; exit 1; }
echo "ok: check.sh finds a new server in order"

curl -s --cacert "$work/ca.crt" "https://$site/api/v1/about" | NAME=$name CONTACT=$contact python3 -Ic '
import json, os, sys
about = json.load(sys.stdin)
wanted = {"host_name": os.environ["NAME"], "host_contact": os.environ["CONTACT"], "youngest_age": 18, "privacy_url": None, "needs_setup": True, "spares": 0, "login_service": None}
if about != wanted:
    sys.exit(f"FAIL: expected {wanted}, got {about}")
'
echo "ok: people can see who runs the server, exactly as typed"

expect "the admin API is not public" 404 "https://$site/twirp/livekit.RoomService/ListRooms"
expect "an invite has a page to open" 200 "https://$site/invite"
expect "a guest pass has a page to open" 200 "https://$site/guest"
expect "joining needs a token" 401 "https://$site/rtc/validate?access_token=not-a-token"

keys_before=$(cat secrets/livekit-keys.yaml)
signing_key=$(cat secrets/call-signing-key)
setup_code=$(cat secrets/setup-code)
two_factor_key=$(cat secrets/two-factor-key)
ai_key=$(cat secrets/ai-key)
if ./setup.sh localhost | grep -q "$setup_code" || [ "$setup_code" != "$(cat secrets/setup-code)" ] ||
    [ "$keys_before" != "$(cat secrets/livekit-keys.yaml)" ] || [ "$signing_key" != "$(cat secrets/call-signing-key)" ] ||
    [ "$two_factor_key" != "$(cat secrets/two-factor-key)" ]; then
    echo "FAIL: setup.sh replaced the keys" >&2
    exit 1
fi
echo "ok: running setup again keeps the keys"

# As on a server from before each of these was there.
mv secrets/two-factor-key "$work/two-factor-key"
mv secrets/call-signing-key "$work/signing-key"
mv secrets/setup-code "$work/setup-code"
if ./setup.sh localhost | grep -q 'setup code' || [ ! -s secrets/setup-code ]; then
    echo "FAIL: setup.sh should add a setup code to an older server without a word" >&2
    exit 1
fi
mv "$work/setup-code" secrets/setup-code
added=$(cat secrets/call-signing-key)
if ! printf %s "$added" | grep -Eqx '[0-9a-f]{64}' || [ "$added" = "$signing_key" ] ||
    [ "$(stat -c '%a %u' secrets/call-signing-key)" != "600 $(stat -c %u secrets/livekit-keys.yaml)" ] ||
    [ "$keys_before" != "$(cat secrets/livekit-keys.yaml)" ]; then
    echo "FAIL: setup.sh did not add a private signing key for calls to an older server" >&2
    exit 1
fi
mv "$work/signing-key" secrets/call-signing-key
if docker compose logs server | grep -q 'NULL9_CALL_SIGNING_KEY'; then
    echo "FAIL: the server did not get its signing key for calls" >&2
    exit 1
fi
echo "ok: the server gets a signing key for calls, and setup adds a missing one"

if ! grep -Eqx '[0-9a-f]{64}' secrets/two-factor-key || cmp -s secrets/two-factor-key "$work/two-factor-key" ||
    [ "$(stat -c '%a %u' secrets/two-factor-key)" != "600 $(stat -c %u secrets/livekit-keys.yaml)" ]; then
    echo "FAIL: setup.sh did not add a private key for two-factor sign-in to an older server" >&2
    exit 1
fi
mv "$work/two-factor-key" secrets/two-factor-key
if docker compose logs server | grep -q 'NULL9_TWO_FACTOR_KEY'; then
    echo "FAIL: the server did not get its key for two-factor sign-in" >&2
    exit 1
fi
echo "ok: the server gets a key for two-factor sign-in, and setup adds a missing one"

# The host may write the key of their own AI there. Most have none, so it starts empty.
printf 'made-up' > secrets/ai-key
./setup.sh localhost > /dev/null
if [ "$ai_key" != "" ] || [ "$(cat secrets/ai-key)" != made-up ] ||
    [ "$(stat -c '%a %u' secrets/ai-key)" != "600 $(stat -c %u secrets/livekit-keys.yaml)" ]; then
    echo "FAIL: setup.sh did not keep the private file for the key of the host's own AI" >&2
    exit 1
fi
: > secrets/ai-key
echo "ok: setup makes a file for the key of the host's own AI, and keeps what is in it"
if [ ! -e secrets/login-client-secret ] || [ -s secrets/login-client-secret ] || [ -s secrets/login-ca.pem ]; then
    echo "FAIL: setup.sh should make empty files for a login service" >&2
    exit 1
fi
# Whatever is in there stays, and the server gets it with its own address.
echo made-up > secrets/login-client-secret
./setup.sh localhost > /dev/null
login=$(docker compose run --rm --no-deps -T -e NULL9_LOGIN_SERVICE=https://127.0.0.1:1/ -e NULL9_LOGIN_CLIENT_ID=null9 \
    server test-own-login < /dev/null 2>&1) || true
if [ "$(cat secrets/login-client-secret)" != made-up ] || ! echo "$login" | grep -q "login service"; then
    echo "FAIL: the server did not get its settings for a login service: $login" >&2
    exit 1
fi
: > secrets/login-client-secret
echo "ok: the server gets the settings for a login service"
if docker compose logs server | grep -q 'NULL9_DOMAIN'; then
    echo "FAIL: the server does not know its domain name, which security keys need" >&2
    exit 1
fi
echo "ok: the server can use security keys"

# As on a server from before the folder was there, and then as on one that lost its settings.
rm -r spare
./setup.sh localhost >/dev/null
echo not-for-the-log > spare/takeover/record
chmod a+r spare/takeover/record
docker compose up -d --force-recreate server 2>/dev/null
tries=0
until docker compose logs server | grep -q 'keeps a record of who is in charge'; do
    tries=$((tries + 1))
    [ "$tries" -lt 30 ] || { echo "FAIL: the server does not say why it stays shut" >&2; exit 1; }
    sleep 1
done
expect "a server that can't read who is in charge stays shut" 502 "https://$site/api/v1/about"
if docker compose logs server | grep -q not-for-the-log; then
    echo "FAIL: the record of who is in charge is in the log" >&2
    exit 1
fi
rm spare/takeover/record
docker compose up -d --force-recreate --wait server 2>/dev/null
expect "and opens without such a record" 200 "https://$site/api/v1/about"

password=$(od -An -N 16 -tx1 /dev/urandom | tr -d ' \n')
set_up() {
    curl -s --cacert "$work/ca.crt" -o /dev/null -w '%{http_code}' -H 'Content-Type: application/json' \
        -d "{\"code\":\"$1\",\"username\":\"$2\",\"password\":\"$password\"}" "https://$site/api/v1/setup"
}
if ! printf %s "$setup_code" | grep -Eqx '([0-9a-f]{4}-){4}[0-9a-f]{4}' ||
    [ "$(stat -c '%a %u' secrets/setup-code)" != "600 $(stat -c %u secrets/livekit-keys.yaml)" ]; then
    echo "FAIL: setup.sh did not make a private setup code" >&2
    exit 1
fi
wrong=$(set_up 0000-0000-0000-0000-0000 stranger) right=$(set_up "$setup_code" tester)
again=$(set_up "$setup_code" stranger)
if [ "$wrong $right $again" != "403 201 409" ]; then
    echo "FAIL: the setup code should make the first account only: $wrong $right $again" >&2
    exit 1
fi
if docker compose logs | grep -q "$setup_code"; then
    echo "FAIL: the setup code is in the logs" >&2
    exit 1
fi
echo "ok: only the setup code makes the first account, and only once"
sign_in

# The numbers have to be those of the machine, read from inside the container.
tries=0
until curl -s --fail --cacert "$work/ca.crt" -H "Authorization: Bearer $session" \
    "https://$site/api/v1/health" > "$work/health"; do
    tries=$((tries + 1))
    [ "$tries" -lt 10 ] || { echo "FAIL: the server does not say how the machine does" >&2; exit 1; }
    sleep 1
done
docker compose exec -T database df -kP /var/lib/postgresql/data | tail -n 1 > "$work/df-database"
df -kP files | tail -n 1 > "$work/df-files"
cat /proc/meminfo > "$work/meminfo"
python3 -I - "$work" <<'EOF'
import json, pathlib, sys
work = pathlib.Path(sys.argv[1])
health = json.loads((work / "health").read_text())
kilobytes = dict(line.split(":") for line in (work / "meminfo").read_text().splitlines())
machine = {"memory": int(kilobytes["MemAvailable"].split()[0]) * 1024}
for name in ("files", "database"):
    machine[name] = int((work / f"df-{name}").read_text().split()[3]) * 1024
for name, free in machine.items():
    found = (health[name] or {}).get("free")
    # Other programs use some meanwhile.
    if found is None or abs(found - free) > 1_000_000_000:
        sys.exit(f"FAIL: {name} has {free} bytes free, but the server says {found}")
EOF
echo "ok: the server knows how full the machine is, also the disk of the database"

server=$(api POST /servers id '{"name":"Test"}')
channel=$(api POST "/servers/$server/channels" id '{"name":"lobby","kind":"voice"}')
call=$(api POST "/channels/$channel/call" token '{}')
expect "a member's call token is accepted" 200 "https://$site/rtc/validate?access_token=$call"

# The answer to a join lists the servers an app asks for its own address. LiveKit
# adds outside companies' unless ours is set.
curl -s --http1.1 --max-time 3 --cacert "$work/ca.crt" -o "$work/join" \
    -H 'Connection: Upgrade' -H 'Upgrade: websocket' -H 'Sec-WebSocket-Version: 13' \
    -H "Sec-WebSocket-Key: $(head -c 16 /dev/urandom | base64)" \
    "https://$site/rtc?access_token=$call&protocol=15" || true
servers=$(grep -aoE '(stun|turn)s?:[][A-Za-z0-9.:-]+' "$work/join" | sort -u)
if [ "$servers" != "turn:127.0.0.1:3478" ]; then
    echo "FAIL: apps should ask only this server for their address, but were given:" >&2
    echo "${servers:-nothing}" >&2
    exit 1
fi
echo "ok: apps are sent to no outside server"

# Otherwise people in a call could reach the owner's home network through the server.
python3 -I check_forwarding.py "$work/join"
echo "ok: the server forwards traffic to no other address"

text=$(api POST "/servers/$server/channels" id '{"name":"files","kind":"text"}')
file=$(api POST "/channels/$text/files" id '{"name":"note.txt","size":6}')
curl -s --fail --cacert "$work/ca.crt" -T - -H "Authorization: Bearer $session" \
    "https://$site/api/v1/files/$file/content" <<EOF || { echo "FAIL: a file could not be uploaded" >&2; exit 1; }
hello
EOF
api POST "/channels/$text/messages" id "{\"nonce\":\"$file\",\"file_ids\":[\"$file\"]}" >/dev/null

# A stand-in whose last day runs when the backup is made.
docker compose exec -T database psql -qU null9 -d null9 -v ON_ERROR_STOP=1 >/dev/null <<EOF
INSERT INTO users (id, username, display_name, password_hash)
    VALUES ('00000000-0000-4000-8000-000000000002', 'standin', 'standin', '');
INSERT INTO members (server_id, user_id, joined_seq)
    VALUES ('$server', '00000000-0000-4000-8000-000000000002', 0);
INSERT INTO stand_ins (server_id, owner_id, stand_in_id, phase, days, hours)
    SELECT id, owner_id, '00000000-0000-4000-8000-000000000002', 'stepping', 30, 336
    FROM servers WHERE id = '$server';
EOF

# The same commands as in docs/self-hosting.md.
docker compose exec -T database pg_dump -U null9 -Fc \
    --exclude-table-data=call_groups --exclude-table-data='direct_*' null9 > "$work/backup"
tar -cf "$work/files.tar" -C files --exclude=./partial .
rm -rf files/??
expect "a lost file is reported as lost" 410 "https://$site/api/v1/files/$file" "$session"
api PATCH "/servers/$server" name '{"name":"Changed after the backup"}' >/dev/null
if echo "not a backup" | ./restore.sh /dev/stdin >/dev/null 2>&1; then
    echo "FAIL: restore.sh accepted a file that is not a backup" >&2
    exit 1
fi
if ./restore.sh "$work/backup" "$work/backup" >/dev/null 2>&1; then
    echo "FAIL: restore.sh accepted shared files that are not a backup" >&2
    exit 1
fi
expect_name "a bad backup file changes nothing" "Changed after the backup"
./restore.sh "$work/backup" "$work/files.tar" 2>/dev/null > "$work/restored"
grep -q 'delete-account' "$work/restored" || { echo "FAIL: restore.sh does not say to delete accounts again" >&2; exit 1; }
signed_out=$session
expect "restoring signs everyone out" 401 "https://$site/api/v1/me" "$signed_out"
sign_in
expect_name "a backup can be restored" Test
restored=$(curl -s --cacert "$work/ca.crt" -H "Authorization: Bearer $session" "https://$site/api/v1/files/$file")
[ "$restored" = hello ] || { echo "FAIL: the shared file was not restored, got '$restored'" >&2; exit 1; }
echo "ok: shared files are restored too"
stand_in=$(docker compose exec -T database psql -qAtU null9 -d null9 \
    -c "SELECT phase, hours, ask_again FROM stand_ins" </dev/null)
[ "$stand_in" = 'waiting|0|t' ] || { echo "FAIL: a stand-in did not start anew, got '$stand_in'" >&2; exit 1; }
echo "ok: nobody gets a server because of the days in a backup"

# Two that answer like Minecraft. One of them listens only for this machine itself.
python3 -Ic '
import socket, threading
said = b"{\"players\": {\"online\": 3, \"max\": 20, \"sample\": [{\"name\": \"Ann\"}]}}"
def listen(address):
    server = socket.create_server(address)
    while True:
        caller = server.accept()[0]
        caller.recv(300)
        caller.sendall(bytes([len(said) + 2, 0, len(said)]) + said)
        caller.close()
threading.Thread(target=listen, args=(("127.0.0.1", 18566),), daemon=True).start()
listen(("0.0.0.0", 18565))
' &
games=$!
if ./game-servers.sh on >/dev/null 2>&1 || ! grep -q '^# ask = ' game-servers.conf; then
    echo "FAIL: game-servers.sh should start with an example of a list" >&2
    exit 1
fi
printf '[ours]\nname = Ours\nask = quake this-machine:18565\n' > game-servers.conf
if ./game-servers.sh on > "$work/games" 2>&1 || ! grep -q '^Line 3: ' "$work/games"; then
    echo "FAIL: game-servers.sh did not say which line is wrong:" >&2
    cat "$work/games" >&2
    exit 1
fi
printf '[%s]\nname = %s\nask = minecraft this-machine:%s\n' ours Ours 18565 inside Inside 18566 > game-servers.conf
./game-servers.sh on > "$work/games" 2>&1 || { cat "$work/games" >&2; exit 1; }
if ! grep -qx 'Ours \[ours\]: answers, 3 playing of 20' "$work/games" ||
    ! grep -qx 'Inside \[inside\]: no answer' "$work/games"; then
    echo "FAIL: game-servers.sh reached the wrong game servers:" >&2
    cat "$work/games" >&2
    exit 1
fi
# Without a container in the list, nothing gets Docker's socket.
if docker inspect null9-test-game-servers-restart-1 >/dev/null 2>&1; then
    echo "FAIL: the program that restarts runs without anything to restart" >&2
    exit 1
fi
if docker inspect null9-test-game-servers-ask-1 | grep -Eq 'docker.sock|secrets|postgresql'; then
    echo "FAIL: the program that asks game servers gets more than it needs" >&2
    exit 1
fi
api PUT "/servers/$server/game-servers/choices" id '{"ids":["ours"]}' >/dev/null
tries=0
until [ "$(api GET "/servers/$server/game-servers" state '')" = up ]; do
    tries=$((tries + 1))
    [ "$tries" -lt 20 ] || { echo "FAIL: the server does not show the game server" >&2; exit 1; }
    sleep 1
done

# One that saves when it is told to stop, as a game does.
game() {
    name=$1
    shift
    docker run -d --name "$name" "$@" --entrypoint sh "$(sed -n 's/^FROM //p' game-servers.Dockerfile)" \
        -c 'trap "echo saved; exit" TERM; echo started; while :; do sleep 1; done' >/dev/null
}
game null9-test-game
list() { printf '[%s]\nname = %s\ncontainer = %s\n' ours Ours "$1" > game-servers.conf; }
part=$(docker inspect --format '{{.Id}}' null9-test-game | cut -c 1-12)
for wrong in null9-test-server-1 "$part" null9-test-nothing; do
    list "$wrong"
    if ./game-servers.sh on > "$work/games" 2>&1 || ! grep -q 'nothing changed. For \[ours\]' "$work/games"; then
        echo "FAIL: game-servers.sh accepted the container $wrong:" >&2
        cat "$work/games" >&2
        exit 1
    fi
done
# Others that must be left alone. docker ps shows the newest first. So each of these comes before
# the listed one that it could be taken for: a name that is the same number, one that begins in the
# same way, and a label with a line in it that names another container as the listed one.
game 90210731
game 090210731
game null9-test-game-2
game null9-test-forger --label "com.docker.compose.project=x
null9-test-game running null9-test-game-2"
list null9-test-game
printf '[number]\nname = Number\ncontainer = 90210731\n' >> game-servers.conf
others() {
    docker inspect --format '{{.Name}} {{.State.StartedAt}}' null9-test-game-2 null9-test-forger \
        090210731 null9-test-server-1 null9-test-database-1 null9-test-caddy-1 null9-test-livekit-1
}
others > "$work/others"
./game-servers.sh on > "$work/games" 2>&1 || { cat "$work/games" >&2; exit 1; }
wait_for() {
    tries=0
    until [ "$(api GET "/servers/$server/game-servers" "$1" '')" = "$2" ]; do
        tries=$((tries + 1))
        [ "$tries" -lt 30 ] || {
            echo "FAIL: the $1 of the game server never was $2" >&2
            docker logs null9-test-game-servers-restart-1 >&2
            exit 1
        }
        sleep 1
    done
}
wait_for container running
docker inspect --format '{{.HostConfig.NetworkMode}} {{json .Mounts}}' null9-test-game-servers-restart-1 > "$work/games"
if ! grep -q '^none ' "$work/games" || grep -Eq 'secrets|postgresql' "$work/games"; then
    echo "FAIL: the program that restarts gets more than it needs" >&2
    exit 1
fi
# What someone could leave there who took over the Null9 server. None of it does anything.
mkdir games/request/null9-test-server-1 games/request/ours
touch games/request/null9-test-database-1 "games/request/\$(reboot)" games/request/ours/x
sleep 5
[ "$(docker logs null9-test-game)" = started ] || { echo "FAIL: a folder restarted the game server" >&2; exit 1; }
rm games/request/ours/x
rmdir games/request/ours
api POST "/servers/$server/game-servers/ours/restart" id '' >/dev/null
wait_for ended worked
wait_for container running
printf 'started\nsaved\nstarted\n' > "$work/expected"
restarts_are() {
    docker logs null9-test-game > "$work/games"
    [ "$(cat "$work/games")" = "$(cat "$work/expected")" ] || { echo "FAIL: $1" >&2; cat "$work/games" >&2; exit 1; }
}
restarts_are "the game server was not restarted once, with time to save"
touch games/request/number
tries=0
until [ "$(docker logs 90210731 | tail -n 1)" = started ] && docker logs 90210731 | grep -q saved; do
    tries=$((tries + 1))
    [ "$tries" -lt 20 ] || { echo "FAIL: a game server with a number as its name was not restarted" >&2; exit 1; }
    sleep 1
done
# Not again within 10 minutes, whatever the Null9 server says, and also after it starts anew.
docker restart null9-test-game-servers-restart-1 >/dev/null
sleep 3
ln -s /etc/passwd games/request/ours
tries=0
while [ -L games/request/ours ]; do
    tries=$((tries + 1))
    [ "$tries" -lt 20 ] || { echo "FAIL: nothing answers the requests" >&2; exit 1; }
    sleep 1
done
sleep 2
restarts_are "a game server was restarted twice within 10 minutes"
others > "$work/others-now"
if [ "$(cat "$work/others")" != "$(cat "$work/others-now")" ]; then
    echo "FAIL: a container that is not in the list was restarted:" >&2
    cat "$work/others" "$work/others-now" >&2
    exit 1
fi
echo "ok: someone in the app can restart a listed game server, and nothing else"

./game-servers.sh off >/dev/null 2>&1
if [ -n "$(api GET "/servers/$server/game-servers" state '')" ]; then
    echo "FAIL: game servers still show after turning them off" >&2
    exit 1
fi
echo "ok: members see the game servers in the host's list, while that is on"

leftover=files/ff/00000000-0000-4000-8000-0000000000ff
kept_leftover=files/kept/00000000-0000-4000-8000-0000000000fe
reported=files/kept/00000000-0000-4000-8000-0000000000fd
stray=files/zz/$file
mkdir -p files/ff files/zz files/partial files/kept
echo stray > "$stray"
gif=files/aa/00000000-0000-4000-8000-0000000000aa
mkdir -p files/aa
echo gif > "$gif"
docker compose exec -T database psql -q -U null9 -d null9 -v ON_ERROR_STOP=1 -c "INSERT INTO gifs
    (id, server_id, name, added_by, size) SELECT '${gif##*/}', id, 'Dance', owner_id, 4 FROM servers LIMIT 1"
echo left > "$leftover"
echo left > "$kept_leftover"
echo reported > "$reported"
docker compose exec -T database psql -qU null9 -d null9 -v ON_ERROR_STOP=1 >/dev/null <<EOF
INSERT INTO reports (id, code, for_host, kind, username, keep_until, body, excerpt)
    VALUES ('00000000-0000-4000-8000-000000000001', 'TEST', true, 'file', 'someone',
        now() + interval '1 day', '', '{}');
INSERT INTO report_files (report_id, file_id, position, name, size, kept)
    VALUES ('00000000-0000-4000-8000-000000000001', '00000000-0000-4000-8000-0000000000fd', 0,
        'reported.txt', 9, true);
EOF
echo arriving > files/partial/00000000-0000-4000-8000-0000000000ff
if echo no | ./clear-files.sh >/dev/null || [ ! -e "$leftover" ]; then
    echo "FAIL: clear-files.sh went on without a yes" >&2
    exit 1
fi
if echo yes | flock files ./clear-files.sh >/dev/null 2>&1 || [ ! -e "$leftover" ] ||
    flock files ./restore.sh "$work/backup" >/dev/null 2>&1; then
    echo "FAIL: clear-files.sh and restore.sh can run at the same time" >&2
    exit 1
fi
docker compose stop database 2>/dev/null
if echo yes | ./clear-files.sh >/dev/null 2>&1 || [ ! -e "$leftover" ]; then
    echo "FAIL: clear-files.sh went on without the database" >&2
    exit 1
fi
docker compose up -d --wait 2>/dev/null
echo yes | ./clear-files.sh >/dev/null
if [ -e "$leftover" ] || [ -e "$kept_leftover" ] || [ ! -e "$reported" ] || [ ! -e "$stray" ] ||
    [ ! -e "$gif" ] || [ ! -e files/partial/00000000-0000-4000-8000-0000000000ff ]; then
    echo "FAIL: clear-files.sh did not delete exactly the leftover file" >&2
    exit 1
fi
expect "a file in a message is not cleared" 200 "https://$site/api/v1/files/$file" "$session"
docker compose exec -T database psql -q -U null9 -d null9 -v ON_ERROR_STOP=1 -c "DELETE FROM gifs"
rm -f "$gif"
copy=$(docker compose exec -T server /null9-server report TEST file 1)
[ "$copy" = reported ] || { echo "FAIL: a reported file could not be read, got '$copy'" >&2; exit 1; }
echo "ok: whoever runs the machine can read a reported file"

postgres_image=$(docker inspect --format '{{.Config.Image}}' "$(docker compose ps -q database)")
as_server() {
    docker run --rm --network none --user 65532 -v null9-test_database-socket:/var/run/postgresql \
        "$postgres_image" psql -d null9 -c 'SELECT 1' -U "$1" >/dev/null 2>&1
}
if ! as_server null9 || as_server postgres; then
    echo "FAIL: the Null9 server has the wrong access to the database" >&2
    exit 1
fi
echo "ok: the Null9 server is not the database's administrator"

# shellcheck source=deploy/test_backups.sh
. ./test_backups.sh

echo "$password" | docker compose exec -T server /null9-server create-admin leaver >/dev/null
if echo tester | docker compose exec -T server /null9-server delete-account leaver >/dev/null 2>&1 ||
    ! echo leaver | docker compose exec -T server /null9-server delete-account leaver >/dev/null ||
    echo leaver | docker compose exec -T server /null9-server delete-account leaver >/dev/null 2>&1; then
    echo "FAIL: delete-account did not delete exactly the account that was confirmed" >&2
    exit 1
fi
echo "ok: an account can be deleted on the server"

# A refused row must not reach the database's log.
if echo "$password" | docker compose exec -T server /null9-server create-admin tester 2>/dev/null; then
    echo "FAIL: the same username was created twice" >&2
    exit 1
fi
if ! docker compose logs database | grep -q 'duplicate key' || docker compose logs database | grep -q tester; then
    echo "FAIL: expected the refused username's error in the database log, without the name" >&2
    exit 1
fi
echo "ok: the database log leaves out what people wrote"

if docker compose logs 2>&1 | grep -qF -e "$session" -e "$signed_out" -e "$call" -e "$password" -e "$signing_key"; then
    echo "FAIL: a token, key or password is in the logs" >&2
    exit 1
fi
echo "ok: no token, key or password in the logs"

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

for port in 0 08480 65536 1000000 http; do
    if ./setup.sh --proxy-port "$port" localhost >/dev/null 2>&1; then
        echo "FAIL: setup.sh accepted $port as a port" >&2
        exit 1
    fi
done
./setup.sh --proxy-port "$proxy_port" localhost >/dev/null
docker compose up -d --wait 2>/dev/null
tries=0
until curl -s -o /dev/null "http://127.0.0.1:$proxy_port/"; do
    tries=$((tries + 1))
    [ "$tries" -lt 30 ] || { echo "FAIL: nothing answers another web proxy" >&2; exit 1; }
    sleep 1
done
check_setup "$proxy_port"
# What check.sh asks through that proxy.
live=$(curl -s "http://127.0.0.1:$proxy_port/live-check" -H 'Connection: keep-alive, Upgrade' -H 'Upgrade: websocket')
not_live=$(curl -s "http://127.0.0.1:$proxy_port/live-check")
if [ "$live, $not_live" != "live: yes, live: no" ]; then
    echo "FAIL: the server does not see what another web proxy passes on: $live, $not_live" >&2
    exit 1
fi
echo "ok: check.sh finds a server behind another web proxy in order"
# Fails to sign in, as another web proxy would pass it on for a caller.
wrong_sign_in() {
    curl -s -o /dev/null -w '%{http_code}' \
        -H "X-Forwarded-For: $1" -H 'Content-Type: application/json' \
        -d '{"username":"nobody","password":"not the password"}' \
        "http://127.0.0.1:$proxy_port/api/v1/sign-in"
}
for _ in $(seq 10); do wrong_sign_in 203.0.113.1 >/dev/null; done
blocked=$(wrong_sign_in 203.0.113.1)
other=$(wrong_sign_in 203.0.113.2)
if [ "$blocked $other" != "429 401" ]; then
    echo "FAIL: behind another web proxy, expected 429 and 401 for two callers, got $blocked and $other" >&2
    exit 1
fi
echo "ok: works behind another web proxy, which tells callers apart"
passed=true
