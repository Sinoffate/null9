#!/bin/sh
# Keeps a copy of this server on a second machine, the spare, which can take its place. Run it as
# root, on the machine itself. See "Keep a copy on a second machine" in
# docs/self-hosting.md, and docs/spare-server.md.
set -eu

fail() {
    echo "Error: $1" >&2
    exit 1
}
usage() {
    cat >&2 <<EOF
On the machine in charge:
  $0 add [private address]   Let a new spare in. Shows a code for it
  $0 renew <number>          Give a spare the new keys. Shows a code for it
  $0 remove <number>         Shut a spare out, and replace the keys that it has
On a spare:
  $0 join <public name> [private address]
                                     Take the code, and copy everything
  $0 take-over               Put this machine in charge
  $0 copy                    Copy everything again: after it was away for too long, or
                                     once another machine took over from this one
On all:
  $0 status                  Who is in charge, and whether the copy is fresh
  $0 take-name               Also answer at the server's own name, once that leads here
EOF
    exit 2
}

here=$(cd "$(dirname "$0")" && pwd -P)
cd "$here"
umask 077
# In settings.env style, but only for this script and setup.sh.
setting() { [ ! -f spare/settings ] || sed -n "s/^$1=//p" spare/settings; }
number=$(setting NULL9_MACHINE_NUMBER)
# By the record that the Null9 server here keeps.
in_charge() { NULL9_RECORD=spare/takeover/record sh spare-parts.sh in-charge; }

# What setup.sh adds to .env, because it writes that file anew each time.
settings() {
    if [ -z "$number" ]; then
        [ ! -s spare/settings ] || echo "Note: the spare from before has to be added again. See docs/self-hosting.md." >&2
        return 0
    fi
    files=$here/compose.yaml:$here/compose.spare.yaml
    # Docker reads this one by itself only as long as COMPOSE_FILE is not set.
    for own in compose.override.yaml compose.override.yml; do
        [ ! -f "$own" ] || files=$files:$here/$own
    done
    echo "COMPOSE_FILE='$files'"
    grep '^NULL9_' spare/settings
}

command=${1:-}
[ $# -eq 0 ] || shift
case $command:$# in
    settings:0) settings; exit 0 ;;
    # For the other scripts.
    is-spare:0) [ -n "$number" ] && [ "$(in_charge)" != "$number" ]; exit ;;
    add:[01] | renew:1 | remove:1 | join:[0-2] | copy:0 | status:0 | take-name:0 | take-over:0) ;;
    take-over:1) [ "$1" = --main-is-off ] || usage ;;
    *) usage ;;
esac

[ "$(id -u)" -eq 0 ] || fail "run this as root, or with sudo"
[ -s .env ] || fail "run setup.sh first"
for tool in openssl base64 flock; do
    command -v "$tool" > /dev/null || fail "$tool is not installed"
done
engine=$(docker version --format '{{.Server.Version}}' 2> /dev/null) || fail "Docker is not running"
# Older ones can't keep an inner network apart from the machine itself.
[ "${engine%%.*}" -ge 28 ] || fail "Docker $engine is too old for this. It needs Docker 28 or newer"

project=${COMPOSE_PROJECT_NAME:-null9}
dc() { docker compose "$@"; }
postgres() { dc exec -T database psql -qAtX -U postgres -v ON_ERROR_STOP=1 "$@"; }
in_spares() { postgres -d spares "$@" < /dev/null; }
hex() { od -An -N "$1" -tx1 /dev/urandom | tr -d ' \n'; }
pin_of() { openssl x509 -in "$1" -noout -pubkey | openssl pkey -pubin -outform der | openssl dgst -sha256 -binary | base64; }
# Half of the hash, which is plenty and still short enough to compare.
fingerprint() { printf %s "$1" | base64 -d | od -An -tx1 | tr -d ' \n' | cut -c 1-32 | sed 's/..../& /g; s/ $//'; }
is_yes() {
    printf 'Type yes to go on: '
    IFS= read -r answer || answer=
    [ "$answer" = yes ]
}
# The containers run as this user.
give() { chown --reference=secrets/livekit-keys.yaml "$@"; }

domain() { sed -n 's/^NULL9_DOMAIN=//p' .env; }
# The private address, the public name, and all public names.
write_settings() {
    cat > spare/new-settings <<EOF
NULL9_MACHINE_NUMBER=$number
NULL9_MACHINE_ADDRESS=$1
NULL9_MACHINE_NAME=$2
NULL9_MACHINE_SITES='$3'
EOF
    # setup.sh may run as someone else. Nothing in here is secret.
    chmod 644 spare/new-settings
    mv spare/new-settings spare/settings
    apply_settings
}
apply_settings() {
    grep -Ev '^(COMPOSE_FILE|NULL9_(MACHINE|SPARE)_[A-Z]*|NULL9_MAIN_ADDRESS)=' .env > spare/new-env || true
    settings >> spare/new-env
    # Keeps the owner of the file.
    cat spare/new-env > .env
    rm spare/new-env
}
# For a machine that has no settings yet.
overlay() {
    NULL9_MACHINE_NUMBER=${number:-0} NULL9_MACHINE_ADDRESS=$address NULL9_MACHINE_NAME=none NULL9_MACHINE_SITES=none \
        docker compose -f compose.yaml -f compose.spare.yaml "$@"
}
start() { dc up -d --no-build "$@" > spare/log 2>&1 || { cat spare/log >&2; return 1; }; }

# Finds the address of this machine in the private network, unless it is given.
find_address() {
    address=${1:-$(setting NULL9_MACHINE_ADDRESS)}
    [ -n "$address" ] || address=$(ip -4 -o addr 2> /dev/null | awk '$2 ~ /^tailscale/ { sub("/.*", "", $4); print $4; exit }')
    [ -n "$address" ] || fail "add the address of this machine in your private network, such as
Tailscale or WireGuard, to the command. It looks like 10.8.0.1"
    # In a container, because not every system has the tool for it.
    overlay run --rm --no-deps -T --entrypoint "sh /spare-parts.sh check-address $address" spare-door < /dev/null 2> spare-check.log || {
        grep '^Error' spare-check.log >&2 || cat spare-check.log >&2
        rm spare-check.log
        exit 1
    }
    rm spare-check.log
}

# The key and certificate of this machine for the tunnel. The key never leaves it.
prepare() {
    mkdir -p spare/tunnel spare/known spare/takeover spare/aside
    chmod 711 spare
    # Nothing in these two is secret, and backups.sh may run as someone else.
    chmod 755 spare/known spare/takeover
    if [ ! -s spare/tunnel/cert.pem ]; then
        openssl req -x509 -newkey ed25519 -nodes -days 36500 -subj /CN=null9 \
            -keyout spare/tunnel/key.pem -out spare/tunnel/new-cert 2> /dev/null
        mv spare/tunnel/new-cert spare/tunnel/cert.pem
    fi
    give -R spare/tunnel
    give spare/known spare/takeover spare/aside
}
# Tells the parts at once which machines there are. They look every few seconds anyway.
note() {
    dc run --rm --no-deps -T --entrypoint "sh /spare-parts.sh note" spare-beat < /dev/null > spare/log 2>&1 ||
        { cat spare/log >&2; fail "the list of machines could not be written"; }
}

is_number() { case $1 in '' | 0* | *[!0-9]* | ????*) return 1 ;; esac; }
is_name() { printf %s "$1" | grep -Eqx '[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?)+'; }
is_key() { printf %s "$1" | grep -Eqx '[0-9a-f]{64}'; }
# The login service chose this one, so it can look like anything on one line.
is_client_secret() { printf %s "$1" | LC_ALL=C grep -Eqx '[ -~]{1,500}'; }

# What both machines must have in common.
facts() {
    echo "null9-join-2 $(domain) $(uname -m)" \
        "$(sed -n 's/^ *image: \(postgres:[^@]*\).*/\1/p' compose.yaml)"
}

# --- The machine in charge ---

must_be_in_charge() {
    main=$(in_charge)
    [ -z "$number" ] || [ "$main" = "$number" ] || fail "this machine is a spare. Do this on machine $main"
    [ -n "$(dc ps -q --status running database)" ] || fail "the server is not running. Start it with: docker compose up -d"
    [ "$(postgres -d postgres -c "SELECT pg_is_in_recovery()" < /dev/null)" = f ] || fail "this machine is still taking over. Try again in a minute"
}

# A role that can only copy the whole database.
make_role() {
    # Without the first setting, an error would put the password into the log.
    postgres -d postgres -f - <<EOF
SET log_min_error_statement = panic;
CREATE ROLE null9_copy_$1 LOGIN REPLICATION CONNECTION LIMIT 5 PASSWORD '$2';
EOF
}

make_database() {
    known=$(postgres -d postgres -c "SELECT count(*) FROM pg_database WHERE datname = 'spares'" < /dev/null)
    # The first version knew no addresses, so its spares have to join again.
    if [ "$known" = 1 ] && [ "$(in_spares -c "SELECT count(*) FROM pg_attribute WHERE attrelid = to_regclass('machines') AND attname = 'pin'")" = 0 ]; then
        postgres -d postgres -c "DROP DATABASE spares WITH (FORCE)" < /dev/null
        known=0
    fi
    [ "$known" = 1 ] || postgres -d postgres -c "CREATE DATABASE spares" < /dev/null
    postgres -d spares -1 -f - > /dev/null 2>&1 < spares.sql || fail "the database could not be prepared"
    # The one rule for the network: only the roles for copying, with their password, and
    # only a copy of the whole. "replication" never covers logical copies or queries.
    dc exec -T database sh -s << 'EOF'
grep -q null9_copy "$PGDATA/pg_hba.conf" ||
    echo 'host replication "/^null9_copy_[0-9]+$" samenet scram-sha-256' >> "$PGDATA/pg_hba.conf"
EOF
    postgres -d postgres -c "SELECT pg_reload_conf()" < /dev/null > /dev/null
    # What was left when a try to add one was cut short.
    for name in $(in_spares -c "SELECT rolname FROM pg_roles WHERE rolname ~ '^null9_copy_[0-9]+$' AND
        rolname NOT IN (SELECT 'null9_copy_' || number FROM machines WHERE removed_at IS NULL)"); do
        forget "${name#null9_copy_}"
    done
    # This machine may have to copy from another one later.
    if [ ! -s spare/password ] || [ "$(postgres -d postgres -c "SELECT count(*) FROM pg_roles WHERE rolname = 'null9_copy_$number'" < /dev/null)" = 0 ]; then
        postgres -d postgres -c "DROP ROLE IF EXISTS null9_copy_$number" < /dev/null
        hex 24 > spare/new-password
        make_role "$number" "$(cat spare/new-password)"
        mv spare/new-password spare/password
    fi
    write_machine "$number" "$(setting NULL9_MACHINE_ADDRESS)" "$(setting NULL9_MACHINE_NAME)" "$(pin_of spare/tunnel/cert.pem)"
}

# All of these were checked, and have no quotes in them.
write_machine() {
    in_spares -c "INSERT INTO machines (number, address, name, pin, last_seen) VALUES ($1, '$2', '$3', '$4', now())
        ON CONFLICT (number) DO UPDATE SET address = excluded.address, name = excluded.name, pin = excluded.pin"
}
ask_about() { in_spares -c "SELECT $2 FROM machines WHERE number = $1 AND removed_at IS NULL"; }

stop_joining() {
    dc --profile joining rm -sf spare-join spare-join-tunnel spare-join-door > /dev/null 2>&1 || true
    rm -rf spare/joining
}

refuse() {
    touch spare/joining/refused
    # Long enough for the other machine to hear it.
    sleep 1
}

# Shows a code, and waits until a machine used it. Takes the number and the password for the
# database, which is empty for a machine that joined before. That one must have the noted
# certificate. For a new one, someone has to say yes. Until then it gets nothing.
let_in() {
    rm -rf spare/joining
    mkdir -p spare/joining/pins
    trap 'stop_joining' EXIT
    trap 'exit 1' INT TERM HUP
    # The secret in the code is a key for the tunnel, so the code itself is never sent, and
    # whoever doesn't have it gets no further than the tunnel.
    secret=$(openssl genpkey -algorithm ed25519 -outform der | base64 | tr -d '\n')
    printf %s "$secret" | base64 -d | openssl pkey -inform der -pubout -outform der |
        openssl dgst -sha256 -binary | base64 > spare/joining/pins/code
    facts > spare/joining/facts
    {
        echo "number=$1"
        echo "password=$2"
        echo "main=$number"
        [ ! -s spare/takeover/record ] || echo "record=$(cat spare/takeover/record)"
        # Whatever else sign-ins come to need goes here, into join() and into remove().
        for key in two-factor-key spare-key link-key login-client-secret; do
            [ ! -s "secrets/$key" ] || echo "$key=$(cat "secrets/$key")"
        done
    } > spare/joining/bundle
    give -R spare/joining
    dc --profile joining up -d --no-build --force-recreate spare-join spare-join-tunnel spare-join-door > spare/joining/log 2>&1 || {
        cat spare/joining/log >&2
        fail "could not wait for the other machine"
    }
    echo
    echo "On the other machine, run ./spare.sh join, and give it this code. It works once, for"
    echo "15 minutes. Send it to nobody:"
    echo
    echo "null9:$(setting NULL9_MACHINE_ADDRESS):$(pin_of spare/tunnel/cert.pem):$secret"
    echo
    echo "Waiting for it. Leave this open. Ctrl+C ends it."
    left=${NULL9_TEST_SECONDS:-900}
    until [ -e spare/joining/certificate ]; do
        [ "$left" -gt 0 ] || return 1
        sleep 1
        left=$((left - 1))
    done
    joined=$(pin_of spare/joining/certificate 2> /dev/null) || joined=
    if [ "${#joined}" -ne 44 ]; then
        refuse
        fail "the other machine sent no certificate"
    fi
    IFS=' ' read -r address name rest < spare/joining/where || true
    if [ -n "$rest" ] || ! sh spare-parts.sh is-private "$address" || ! is_name "$name"; then
        refuse
        fail "the other machine sent no private address and name that can be right"
    fi
    if [ "$(in_spares -c "SELECT count(*) FROM machines WHERE removed_at IS NULL AND number <> $1 AND (address = '$address' OR lower(name) = lower('$name'))")" != 0 ]; then
        refuse
        fail "the other machine says that it is at $address and $name, but one of your machines is there already"
    fi
    if [ -n "$2" ]; then
        echo "A machine used the code. It got nothing yet. Apps will look for it at"
        echo "https://$name, and this machine at $address. Compare its fingerprint with"
        echo "the one that the other machine shows. They have to be the same:"
        echo
        echo "    $(fingerprint "$joined")"
        echo
        is_yes || joined=
    elif [ "$joined" != "$(ask_about "$1" pin)" ]; then
        echo "Another machine than spare $1 used the code. It got nothing."
        joined=
    fi
    if [ -z "$joined" ]; then
        refuse
        return 1
    fi
    touch spare/joining/allowed
    for _ in $(seq 60); do
        [ ! -e spare/joining/complete ] || return 0
        [ ! -e spare/joining/broken ] || return 1
        sleep 1
    done
    return 1
}

restart_tunnels() {
    note
    start --force-recreate spare-tunnel spare-files-tunnel spare-ask || fail "the tunnel did not start"
}

forget() {
    postgres -d spares -v number="$1" -f - > /dev/null <<'EOF'
SET client_min_messages = error;
UPDATE machines SET removed_at = now() WHERE number = :number AND removed_at IS NULL;
SELECT format('ALTER ROLE %I NOLOGIN', rolname) FROM pg_roles WHERE rolname = 'null9_copy_' || :number \gexec
SELECT pg_terminate_backend(active_pid) FROM pg_replication_slots WHERE slot_name = 'machine_' || :number AND active;
SELECT pg_terminate_backend(pid) FROM pg_stat_replication WHERE usename = 'null9_copy_' || :number;
SELECT pg_sleep(0.5);
SELECT pg_drop_replication_slot(slot_name) FROM pg_replication_slots WHERE slot_name = 'machine_' || :number;
SELECT format('DROP ROLE IF EXISTS %I', 'null9_copy_' || :number) \gexec
EOF
}

add() {
    must_be_in_charge
    finish_new_key
    [ -s secrets/two-factor-key ] || fail "run setup.sh first"
    find_address "${1:-}"
    echo "Whoever has the other machine can read everything that this server can: messages in"
    echo "channels, files, password hashes and the keys of authenticator apps. Not calls or"
    echo "private messages. It can also take the place of this one."
    if [ -z "$number" ]; then
        echo "The server is away for a few seconds now. Calls go on."
    fi
    is_yes || fail "nothing was changed"
    prepare
    # Signs who is in charge.
    new_key spare-key
    if [ -z "$number" ]; then
        number=1
        write_settings "$address" "$(domain)" "$(domain)"
    else
        write_settings "$address" "$(setting NULL9_MACHINE_NAME)" "$(sites)"
    fi
    start --wait database || fail "the database did not start"
    make_database
    note
    start || fail "the tunnel did not start"

    [ "$(in_spares -c "SELECT count(*) FROM machines WHERE removed_at IS NULL AND number <> $number")" -lt 4 ] || fail "there are 4 spares already"
    new=$(in_spares -c "SELECT nextval('numbers')")
    password=$(hex 24)
    make_role "$new" "$password"
    if ! let_in "$new" "$password"; then
        stop_joining
        forget "$new"
        fail "no machine joined. Run this again for a new code"
    fi
    write_machine "$new" "$address" "$name" "$joined"
    restart_tunnels
    echo "Machine $new is let in, and copies everything now. This machine is number $number."
}

must_know() {
    must_be_in_charge
    if ! is_number "$1" || [ -z "$number" ] || [ "$1" = "$number" ] || [ -z "$(ask_about "$1" number)" ]; then
        fail "there is no spare $1"
    fi
}

renew() {
    must_know "$1"
    finish_new_key
    let_in "$1" "" || fail "the machine did not get the new keys. Run this again for a new code"
    write_machine "$1" "$address" "$name" "$joined"
    restart_tunnels
    echo "Spare $1 has the new keys."
}

# Seals the keys of authenticator apps with a new key, and signs the record of who is in charge
# with one. If it is cut short, the next run goes on: the server's commands take what was done
# already.
finish_new_key() {
    if [ ! -s secrets/new-two-factor-key ] && [ ! -s secrets/new-spare-key ]; then return 0; fi
    dc stop server > /dev/null 2>&1
    for key in two-factor-key:reseal-two-factor spare-key:sign-record-again; do
        new=secrets/new-${key%:*}
        [ -s "$new" ] || continue
        dc run --rm --no-deps -T server "${key#*:}" < "$new" 2> spare/log || {
            cat spare/log >&2
            fail "the new ${key%:*} is not in use yet, and the server is stopped. Run this again"
        }
        mv "$new" "secrets/${key%:*}"
    done
    start || fail "the server did not start"
}
new_key() {
    [ ! -s "secrets/$1" ] || return 0
    hex 32 > secrets/new-key
    give secrets/new-key
    mv secrets/new-key "secrets/$1"
}

remove() {
    must_know "$1"
    echo "This shuts out spare $1, and replaces the keys that it has. The server is away for a few"
    echo "seconds. Good to know before you go on:"
    echo "- The copy on that machine stays there until you erase it. docs/self-hosting.md says how."
    echo "- If someone else has it now, people have to change their passwords and set up their"
    echo "  authenticator apps again."
    echo "- secrets/two-factor-key changes. The copy that you keep of it now belongs to the"
    echo "  backups you made until today. Save the new one for later ones."
    if [ -s secrets/login-client-secret ]; then
        echo "- The spare can still ask your login service as Null9. Once this is done, make a new"
        echo "  client secret there, end all sign-ins of Null9, and take out the spare's address."
        echo "  docs/self-hosting.md says how."
    fi
    is_yes || fail "nothing was changed"
    forget "$1"
    restart_tunnels
    new_key new-spare-key
    new_key new-two-factor-key
    if [ -s secrets/link-key ]; then
        echo "The spare also has link-key. A new one ends all links with other servers. To keep the"
        echo "links, press Enter."
        if is_yes; then
            rm secrets/link-key
            new_key link-key
        fi
    fi
    finish_new_key
    others=$(in_spares -c "SELECT number FROM machines WHERE removed_at IS NULL AND number <> $number ORDER BY number")
    if [ -n "$others" ]; then
        echo "Spare $1 is shut out. The others need the new keys, or people can't use their"
        echo "authenticator apps there. Run here, one after another:"
        for other in $others; do echo "  $0 renew $other"; done
        return 0
    fi
    if [ -s spare/takeover/record ]; then
        # There was a takeover once. The server needs its number, key and list to read who is in
        # charge, and stays shut without them. One that took over would also forget its own name.
        echo "Spare $1 is shut out. There are no spares now. This machine keeps its settings, because"
        echo "a spare took over once."
        return 0
    fi
    # Without a spare, the database goes back to having no network at all.
    postgres -d postgres -c "DROP ROLE null9_copy_$number" < /dev/null
    rm spare/settings spare/password
    number=
    apply_settings
    # Waiting for every part fails with those that have no health check, such as backup-check.
    { start --remove-orphans && start --wait server; } || fail "the server did not start"
    echo "Spare $1 is shut out. There are no spares now, so the tunnel is off."
}

# --- A spare ---

join() {
    if [ -n "$number" ]; then
        [ "$(in_charge)" != "$number" ] || fail "this machine is in charge. Run this on the other"
        name=${1:-$(setting NULL9_MACHINE_NAME)}
    else
        [ $# -gt 0 ] || fail "add the public name that this machine has, such as spare.example.org"
        name=$1
        # Its database gets replaced, so there must be none.
        if docker volume inspect "${project}_database" > /dev/null 2>&1 || [ -n "$(find files -type f 2> /dev/null | head -n 1)" ]; then
            fail "this machine has a Null9 server already, and joining would replace it. If nothing
in it is needed, delete it first: docker compose down --volumes, and what is in files/"
        fi
        [ "$(echo "$name" | tr '[:upper:]' '[:lower:]')" != "$(domain | tr '[:upper:]' '[:lower:]')" ] ||
            fail "this machine needs a name of its own. $name is that of your server"
    fi
    is_name "$name" || fail "'$name' is not a public name, such as spare.example.org"
    docker image inspect "$project-server" > /dev/null 2>&1 || fail "there is no Null9 on this machine yet. Run this first: docker compose build server"
    find_address "${2:-}"
    own_address=$address
    printf 'The code from the main machine: '
    IFS= read -r code || code=
    echo
    IFS=: read -r word main_address main_pin secret rest <<EOF
$code
EOF
    if [ "$word" != null9 ] || [ -n "$rest" ] ||
        ! sh spare-parts.sh is-private "$main_address" ||
        ! printf %s "$main_pin" | grep -Eqx '[A-Za-z0-9+/]{43}=' ||
        ! printf %s "$secret" | grep -Eqx '[A-Za-z0-9+/]{64}'; then
        fail "that is not the whole code"
    fi
    prepare
    rm -rf spare/joining
    mkdir spare/joining
    trap 'rm -rf spare/joining' EXIT
    trap 'exit 1' INT TERM HUP
    printf %s "$secret" | base64 -d | openssl pkey -inform der -out spare/joining/key 2> /dev/null ||
        fail "that is not the whole code"
    openssl req -x509 -key spare/joining/key -days 2 -subj /CN=null9 -out spare/joining/certificate 2> /dev/null ||
        fail "that is not the whole code"
    printf '%s\n' "$main_pin" > spare/joining/main-pin
    facts > spare/joining/facts
    echo "$own_address $name" > spare/joining/where
    echo "$main_address" > spare/joining/address
    give -R spare/joining
    echo "The main machine asks before it lets this one in. Compare the fingerprint there with"
    echo "this one, and type yes there only if they are the same:"
    echo
    echo "    $(fingerprint "$(pin_of spare/tunnel/cert.pem)")"
    echo
    result=0
    overlay --profile joining run --rm --no-deps -T spare-knock < /dev/null 2> spare/log || result=$?
    answer=spare/joining/answer
    case $(grep -vx wait "$answer" 2> /dev/null | head -n 1) in
        different)
            echo "The main machine has:  $(sed -n 2p "$answer" | tr -cd 'A-Za-z0-9:._ -')" >&2
            echo "This machine has:      $(facts)" >&2
            fail "the address of the server, the kind of processor and the database have to be the
same. Update this machine, or run setup.sh with the main's address. The code still works"
            ;;
        refused) fail "the main machine did not let this one in" ;;
        used) fail "the code was used already. Get a new one on the main machine" ;;
    esac
    if [ "$result" -ne 0 ]; then
        cat spare/joining/log spare/log >&2 2> /dev/null || true
        fail "the main machine can't be reached at $main_address, or the code is not valid any more"
    fi
    given() { sed -n "s/^$1=//p" "$answer"; }
    given_number=$(given number) password=$(given password) main=$(given main) record=$(given record)
    if ! is_number "$given_number" || ! is_number "$main"; then fail "the main machine gave no number"; fi
    if [ -n "$record" ] && ! printf %s "$record" | grep -Eqx '[A-Za-z0-9_.-]{1,1024}'; then fail "the main machine gave a record that is not one"; fi
    for key in two-factor-key spare-key link-key login-client-secret; do
        value=$(given "$key")
        [ -n "$value" ] || continue
        check=is_key
        [ "$key" != login-client-secret ] || check=is_client_secret
        "$check" "$value" || fail "the main machine gave a $key that is not one"
        printf %s "$value" > secrets/new-key
        give secrets/new-key
        mv secrets/new-key "secrets/$key"
    done
    # Its signature has to fit the new key.
    if [ -n "$record" ]; then
        printf %s "$record" > spare/takeover/new-record
        give spare/takeover/new-record
        mv spare/takeover/new-record spare/takeover/record
    fi
    names=$name
    if [ -z "$password" ]; then
        [ "$number" = "$given_number" ] || fail "the code was for a spare that joined before"
        [ "$name" != "$(setting NULL9_MACHINE_NAME)" ] || names=$(sites)
        write_settings "$own_address" "$name" "$names"
        { start && start --force-recreate server; } || fail "the server did not start again"
        echo "This spare has the new keys."
        return 0
    fi
    number=$given_number
    printf '%s' "$password" > spare/password
    # Until it has the copy, which names all machines.
    echo "$main 7891 $main_address $main_pin" > spare/known/ways
    give spare/known/ways
    write_settings "$own_address" "$name" "$names"
    copy
}

in_copy() { dc run --rm --no-deps -T "$@" < /dev/null; }

# How much was written here since the main can't have it any more. A few seconds too much.
written_since() {
    postgres -d null9 -v since="$1" -v machine="$number" -f - <<'EOF'
SELECT (SELECT count(*) FROM messages WHERE created_at > since.at) || ' messages and ' ||
    (SELECT count(*) FROM log WHERE created_at > since.at) || ' entries of the server''s log'
FROM (SELECT greatest(:'since'::timestamptz, (SELECT max(copied_until) FROM takeovers WHERE machine = :machine)) AS at) AS since
EOF
}

# This machine was in charge, and has a database of its own. It is never mixed with the other,
# but set aside for a while.
set_aside() {
    echo "This machine was in charge before, and machine $main is now. To follow that one, everything"
    echo "here is replaced with a copy of what is there."
    file=
    if start --wait database; then
        since=$(in_spares -c "SELECT coalesce(last_seen, joined_at) FROM machines WHERE number = $main") || since=
        written=$(written_since "${since:-1970-01-01}") || written="nobody knows how many messages"
        echo "Written here after the two parted, or in the seconds before: $written."
        echo "If this machine was still running when the other took over, nothing of that is missing there."
        echo "The database is kept in $here/spare/aside for 30 days, and only root can read it. Shared"
        echo "files that the other machine doesn't have are deleted."
        file=spare/aside/$(date -u +%Y-%m-%dT%H%M%SZ).backup
    else
        echo "The database here does not start, so it CAN'T be kept. What was written here after the two"
        echo "parted is lost."
    fi
    is_yes || fail "nothing was changed"
    [ -n "$file" ] || return 0
    # Like every backup: without what must not come back.
    if ! dc exec -T database pg_dump -U null9 -Fc --exclude-table-data=call_groups --exclude-table-data='direct_*' null9 \
        < /dev/null > "$file" || [ ! -s "$file" ]; then
        rm -f "$file"
        fail "the old database could not be kept, so nothing was changed. Is the disk full?"
    fi
}

copy() {
    [ -n "$number" ] || fail "this machine is not a spare"
    main=$(in_charge)
    [ "$main" != "$number" ] || fail "this machine is in charge, as far as it knows. If another one is, start this one first,
so that it can ask: docker compose up -d"
    grep -q "^$main " spare/known/ways || fail "this machine doesn't know where machine $main is. Get a code there with: ./spare.sh renew $number"
    PGPASSWORD=$(cat spare/password)
    export PGPASSWORD
    conninfo="host=spare-way port=7885 user=null9_copy_$number connect_timeout=5 application_name=machine_$number"
    # shellcheck disable=SC2016 # For the shell in there.
    if in_copy --entrypoint sh database -c '[ -s "$PGDATA/PG_VERSION" ] && [ ! -e "$PGDATA/standby.signal" ]' 2> /dev/null; then
        set_aside
    fi
    if grep -q '^COMPOSE_PROFILES=.*backups' .env; then
        ./backups.sh off > /dev/null 2>&1
        echo "Nightly backups are off here now. Turn them on where the server runs: ./backups.sh on"
    fi
    # Everything in the old copy goes, also if the new one fails.
    dc rm -sf server database spare-fetch spare-beat > /dev/null 2>&1
    start spare-way spare-files-way || fail "the tunnel did not start"
    # shellcheck disable=SC2016 # For the shell in there.
    empty() { in_copy --entrypoint sh database -c 'find "$PGDATA" -mindepth 1 -delete; chmod 700 "$PGDATA"'; }
    empty 2> spare/log || { cat spare/log >&2; fail "the old copy could not be deleted"; }
    tries=0
    until in_copy -e PGPASSWORD --entrypoint psql database "$conninfo replication=true" -qAtXc IDENTIFY_SYSTEM > /dev/null 2> spare/log; do
        tries=$((tries + 1))
        if [ "$tries" -ge 20 ]; then
            grep -v Container spare/log >&2 || true
            fail "the main machine does not let this one copy. Is it running, and is this spare still
in the list of ./spare.sh status there? To try again: $0 copy"
        fi
        sleep 2
    done
    # One from last time would be in the way.
    in_copy -e PGPASSWORD --entrypoint psql database "$conninfo replication=true" -qAtXc "DROP_REPLICATION_SLOT machine_$number WAIT" > /dev/null 2>&1 || true
    echo "Copying the database. This can take a while."
    if ! in_copy -e PGPASSWORD --entrypoint pg_basebackup database -d "$conninfo" -D /var/lib/postgresql/data \
        -X stream -C -S "machine_$number" -R -c fast --compress server-zstd:1 2> spare/log; then
        grep -v Container spare/log >&2 || true
        empty 2> /dev/null || true
        fail "the copy was cut short. To try again: $0 copy"
    fi
    start --wait database || fail "the copy did not start"
    note
    start || fail "the copy did not start"
    tries=0
    until follows; do
        tries=$((tries + 1))
        [ "$tries" -lt 30 ] || fail "the copy is there, but does not follow. See: docker compose logs database"
        sleep 1
    done
    echo "This machine is spare $number now, and follows machine $main. Shared files arrive in the"
    echo "next minutes. Look now and then: $0 status"
}

# Not whether it runs: a copy that lost its place runs on and looks fine.
follows() {
    [ "$(postgres -d postgres -c "SELECT count(*) FROM pg_stat_wal_receiver WHERE status = 'streaming' AND pg_is_in_recovery()" < /dev/null 2> /dev/null)" = 1 ]
}

take_over() {
    [ -n "$number" ] || fail "this machine is not a spare"
    [ "$(in_charge)" != "$number" ] || fail "this machine is in charge already"
    if [ -n "${1:-}" ]; then
        age=$(age) || fail "the copy does not run. Start it with: docker compose up -d"
        echo "Go on only if the other machine is switched off or without a network. If it runs, there are"
        echo "two servers until they can reach each other, and what is written on the other one is lost."
        echo "The copy here is $((age / 60)) minutes and $((age % 60)) seconds old. What was written after that is missing."
        [ "$age" -le 3600 ] || echo "Because it is that old, everyone has to sign in again."
        is_yes || fail "nothing was changed"
    fi
    if ! dc exec -T server /null9-server take-over "$@" < /dev/null; then
        [ -n "${1:-}" ] || echo "If it is off, and won't be back soon: $0 take-over --main-is-off" >&2
        exit 1
    fi
    echo "Left for you:"
    echo "- The app doesn't look for this machine by itself yet. So let the name $(domain) lead"
    echo "  here, and then run: $0 take-name"
    echo "- Once the other machine is back, run ./spare.sh copy on it. Then it follows this one."
    echo "- Nightly backups, if you want them: ./backups.sh on"
}

sites() { setting NULL9_MACHINE_SITES | tr -d "'"; }

take_name() {
    [ -n "$number" ] || fail "this machine has no spare, so the name is its own"
    write_settings "$(setting NULL9_MACHINE_ADDRESS)" "$(setting NULL9_MACHINE_NAME)" "$(setting NULL9_MACHINE_NAME), $(domain)"
    start --force-recreate caddy || fail "the web server did not start"
    echo "This machine answers at $(domain) too, as soon as that name leads here. If it doesn't"
    echo "after a few minutes, see: docker compose logs caddy"
}

# In seconds.
age() { in_spares -c "SELECT greatest(extract(epoch FROM clock_timestamp() - at), 0)::bigint FROM sign_of_life" 2> /dev/null; }

status() {
    if [ -z "$number" ]; then
        echo "There is no spare."
        return 0
    fi
    main=$(in_charge)
    if [ "$main" = "$number" ]; then
        echo "This is machine $number, and it is in charge. Its spares:"
        in_spares -F ' ' -c "
            SELECT 'Spare ' || number || ' (' || name || '): ' || CASE
                WHEN s.active THEN 'follows, ' || pg_size_pretty(greatest(pg_current_wal_lsn() - r.flush_lsn, 0)) || ' behind'
                WHEN dropped_at IS NOT NULL OR s.slot_name IS NULL THEN 'has to copy everything again: run spare.sh copy on it'
                ELSE 'AWAY since ' || to_char(last_seen, 'YYYY-MM-DD HH24:MI TZ') END
            FROM machines LEFT JOIN pg_replication_slots s ON s.slot_name = 'machine_' || number
                LEFT JOIN pg_stat_replication r ON r.pid = s.active_pid
            WHERE removed_at IS NULL AND number <> $number ORDER BY number"
        return 0
    fi
    age=$(age) || fail "the copy does not run. Start it with: docker compose up -d"
    echo "This is spare $number. Machine $main is in charge."
    if [ "$(postgres -d postgres -c "SELECT pg_is_in_recovery()" < /dev/null)" = f ]; then
        echo "It was in charge before, and serves nobody now. To follow the other one: $0 copy"
        exit 1
    fi
    # As in spare-parts.sh.
    stored=$(postgres -d null9 -c "SELECT CASE WHEN to_regclass('public.gifs') IS NULL
        THEN 'SELECT id FROM files WHERE uploaded'
        ELSE 'SELECT id FROM files WHERE uploaded AND gif_id IS NULL UNION ALL SELECT id FROM gifs'
        END" < /dev/null)
    waiting=$(postgres -d null9 -c "$stored" < /dev/null | while read -r id; do
        [ -e "files/${id#"${id%??}"}/$id" ] || echo "$id"
    done | wc -l)
    echo "Shared files that are not here yet: $waiting"
    if follows && [ "$age" -le 60 ]; then
        echo "It follows. The copy is $age seconds old."
    else
        echo "It does NOT follow. The copy is $((age / 60)) minutes old."
        echo "If ./spare.sh status on machine $main says so, copy everything again: $0 copy"
        exit 1
    fi
}

if [ "$command" != status ]; then
    mkdir -p spare
    exec 9< spare
    flock -n 9 || fail "spare.sh is already running"
fi
"$(echo "$command" | tr - _)" "$@"
