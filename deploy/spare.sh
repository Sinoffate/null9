#!/bin/sh
# Keeps a copy of this server on a second machine, the spare. Run it as root, on the machine
# itself: nothing in the app can do this. See "Keep a copy on a second machine" in
# docs/self-hosting.md, and docs/spare-server.md.
set -eu

fail() {
    echo "Error: $1" >&2
    exit 1
}
usage() {
    cat >&2 <<EOF
On the main machine:
  $0 add [private address]   Let a new spare in. Shows a code for it
  $0 renew <number>          Give a spare the new keys. Shows a code for it
  $0 remove <number>         Shut a spare out, and replace the keys that it has
On the spare:
  $0 join                    Take the code, and copy everything
  $0 copy                    Copy everything again, after it was away for too long
On both:
  $0 status                  Whether the copy is fresh
EOF
    exit 2
}

here=$(cd "$(dirname "$0")" && pwd -P)
cd "$here"
umask 077
# In settings.env style, but only for this script and setup.sh.
setting() { [ ! -f spare/settings ] || sed -n "s/^$1=//p" spare/settings; }
role=$(setting ROLE)

# What setup.sh adds to .env, because it writes that file anew each time.
settings() {
    [ -n "$role" ] || return 0
    files=$here/compose.yaml:$here/compose.spare-$role.yaml
    # Docker reads this one by itself only as long as COMPOSE_FILE is not set.
    for name in compose.override.yaml compose.override.yml; do
        [ ! -f "$name" ] || files=$files:$here/$name
    done
    echo "COMPOSE_FILE='$files'"
    grep '^NULL9_' spare/settings
}

command=${1:-}
[ $# -eq 0 ] || shift
case $command:$# in
    settings:0) settings; exit 0 ;;
    add:[01] | renew:1 | remove:1 | join:0 | copy:0 | status:0) ;;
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

write_settings() {
    printf '%s\n' "$@" > spare/new-settings
    # setup.sh may run as someone else. Nothing in here is secret.
    chmod 644 spare/new-settings
    mv spare/new-settings spare/settings
    role=$(setting ROLE)
    apply_settings
}
apply_settings() {
    grep -Ev '^(COMPOSE_FILE|NULL9_SPARE_[A-Z]*|NULL9_MAIN_ADDRESS)=' .env > spare/new-env || true
    settings >> spare/new-env
    # Keeps the owner of the file.
    cat spare/new-env > .env
    rm spare/new-env
}

# The key and certificate of this machine for the tunnel. The key never leaves it.
prepare() {
    mkdir -p spare/tunnel/pins
    chmod 711 spare
    if [ ! -s spare/tunnel/cert.pem ]; then
        openssl req -x509 -newkey ed25519 -nodes -days 36500 -subj /CN=null9 \
            -keyout spare/tunnel/key.pem -out spare/tunnel/new-cert 2> /dev/null
        mv spare/tunnel/new-cert spare/tunnel/cert.pem
    fi
    give -R spare/tunnel
}

is_number() { case $1 in '' | 0* | *[!0-9]* | ????*) return 1 ;; esac; }
is_key() { printf %s "$1" | grep -Eqx '[0-9a-f]{64}'; }
# The login service chose this one, so it can look like anything on one line.
is_client_secret() { printf %s "$1" | LC_ALL=C grep -Eqx '[ -~]{1,500}'; }

# What both machines must have in common.
facts() {
    echo "null9-join-1 $(sed -n 's/^NULL9_DOMAIN=//p' .env) $(uname -m)" \
        "$(sed -n 's/^ *image: \(postgres:[^@]*\).*/\1/p' compose.yaml)"
}

# --- The main machine ---

must_be_main() {
    [ "$role" != copy ] || fail "this machine is a spare. Do this on the main machine"
    [ -n "$(dc ps -q --status running database)" ] || fail "the server is not running. Start it with: docker compose up -d"
}

make_database() {
    if [ "$(postgres -d postgres -c "SELECT count(*) FROM pg_database WHERE datname = 'spares'" < /dev/null)" = 0 ]; then
        postgres -d postgres -c "CREATE DATABASE spares" < /dev/null
    fi
    # A database of its own, so that backups and restoring leave it alone. The Null9 server's
    # role can only call beat() and read the time.
    postgres -d spares -1 -f - > /dev/null 2>&1 <<'EOF' || fail "the database could not be prepared"
REVOKE ALL ON SCHEMA public FROM PUBLIC;
GRANT USAGE ON SCHEMA public TO null9;
-- A number is never used twice, so removed machines stay in here.
CREATE TABLE IF NOT EXISTS machines (
    number int PRIMARY KEY CHECK (number > 1),
    added_at timestamptz NOT NULL DEFAULT now(),
    -- Empty until it has joined.
    joined_at timestamptz,
    last_seen timestamptz,
    -- How often the host was told that it is away.
    told int NOT NULL DEFAULT 0,
    -- When it was away for too long. It has to copy everything again.
    dropped_at timestamptz,
    removed_at timestamptz
);
-- One row: the last sign of life of the main machine.
CREATE TABLE IF NOT EXISTS sign_of_life (is_only boolean PRIMARY KEY DEFAULT true CHECK (is_only), at timestamptz NOT NULL);
INSERT INTO sign_of_life (at) VALUES (now()) ON CONFLICT DO NOTHING;
GRANT SELECT ON sign_of_life TO null9;

CREATE OR REPLACE FUNCTION beat() RETURNS SETOF text LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp AS $$
DECLARE
    this_moment timestamptz := clock_timestamp();
    before timestamptz;
    pause interval;
    machine record;
    place record;
BEGIN
    SELECT at INTO before FROM public.sign_of_life FOR UPDATE;
    UPDATE public.sign_of_life SET at = this_moment;
    -- While this machine was off, no spare could reach it, so that time doesn't count.
    pause := this_moment - before;
    IF pause > interval '1 minute' THEN
        UPDATE public.machines SET last_seen = least(last_seen + pause, this_moment) WHERE removed_at IS NULL;
    END IF;

    FOR machine IN SELECT * FROM public.machines WHERE joined_at IS NOT NULL AND removed_at IS NULL ORDER BY number LOOP
        SELECT active, wal_status INTO place FROM pg_replication_slots
            WHERE slot_name = 'machine_' || machine.number;
        IF place.active THEN
            IF machine.told > 0 OR machine.dropped_at IS NOT NULL THEN
                RETURN NEXT format('Spare %s is back.', machine.number);
            END IF;
            UPDATE public.machines SET last_seen = this_moment, told = 0, dropped_at = NULL WHERE number = machine.number;
            CONTINUE;
        END IF;
        -- The place is new, for a spare that is copying everything again. Its time starts now.
        IF machine.dropped_at IS NOT NULL AND place.wal_status IS DISTINCT FROM 'lost' AND place.wal_status IS NOT NULL THEN
            UPDATE public.machines SET last_seen = this_moment, dropped_at = NULL WHERE number = machine.number;
            CONTINUE;
        END IF;
        IF place.wal_status = 'lost' OR (place.wal_status IS NOT NULL AND machine.last_seen < this_moment - interval '7 days') THEN
            PERFORM pg_drop_replication_slot('machine_' || machine.number);
            UPDATE public.machines SET dropped_at = this_moment WHERE number = machine.number;
            RETURN NEXT format('Spare %s was away for too long. Run "spare.sh copy" on it to copy everything again.', machine.number);
        ELSIF machine.told = 0 AND machine.last_seen < this_moment - interval '1 hour'
            OR machine.told = 1 AND machine.last_seen < this_moment - interval '1 day' THEN
            UPDATE public.machines SET told = told + 1 WHERE number = machine.number;
            RETURN NEXT format('Spare %s has been away since %s. What is written now is not on it.',
                machine.number, to_char(machine.last_seen, 'YYYY-MM-DD HH24:MI TZ'));
        END IF;
    END LOOP;

    -- The role for copying can make places of any name. Nobody else needs one here.
    FOR place IN SELECT slot_name FROM pg_replication_slots WHERE NOT active AND NOT temporary AND slot_name NOT IN
        (SELECT 'machine_' || number FROM public.machines WHERE removed_at IS NULL) LOOP
        PERFORM pg_drop_replication_slot(place.slot_name);
        RETURN NEXT 'Dropped a place that belongs to no spare.';
    END LOOP;
END $$;
REVOKE ALL ON FUNCTION beat() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION beat() TO null9;
EOF
    # The one rule for the network: only the roles for copying, with their password, and
    # only a copy of the whole. "replication" never covers logical copies or queries.
    dc exec -T database sh -s << 'EOF'
grep -q null9_copy "$PGDATA/pg_hba.conf" ||
    echo 'host replication "/^null9_copy_[0-9]+$" samenet scram-sha-256' >> "$PGDATA/pg_hba.conf"
EOF
    postgres -d postgres -c "SELECT pg_reload_conf()" < /dev/null > /dev/null
}

stop_joining() {
    dc --profile joining rm -sf spare-join spare-join-tunnel spare-join-door > /dev/null 2>&1 || true
    rm -rf spare/joining
}

# Shows a code, and waits until a machine used it. Takes the number and the password for the
# database, which is empty for a machine that joined before. That one must have the noted
# certificate. For a new one, someone has to say yes. Until then it gets nothing.
let_in() {
    address=$(setting NULL9_SPARE_ADDRESS)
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
    echo "null9:$address:$(pin_of spare/tunnel/cert.pem):$secret"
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
        touch spare/joining/refused
        fail "the other machine sent no certificate"
    fi
    if [ -n "$2" ]; then
        echo "A machine used the code. It got nothing yet. Compare its fingerprint with the one that"
        echo "the other machine shows. They have to be the same:"
        echo
        echo "    $(fingerprint "$joined")"
        echo
        is_yes || joined=
    elif [ "$joined" != "$(cat "spare/tunnel/pins/$1")" ]; then
        echo "Another machine than spare $1 used the code. It got nothing."
        joined=
    fi
    if [ -z "$joined" ]; then
        touch spare/joining/refused
        # Long enough for the other machine to hear it.
        sleep 1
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
    dc up -d --no-build --force-recreate spare-tunnel spare-files-tunnel > /dev/null 2>&1 || fail "the tunnel did not start"
}

forget() {
    # Ends the copying first, or its place can't be dropped.
    rm -f "spare/tunnel/pins/$1"
    restart_tunnels
    postgres -d spares -v number="$1" -f - > /dev/null <<'EOF'
SET client_min_messages = error;
UPDATE machines SET removed_at = now() WHERE number = :number AND removed_at IS NULL;
SELECT pg_terminate_backend(active_pid) FROM pg_replication_slots WHERE slot_name = 'machine_' || :number AND active;
SELECT pg_terminate_backend(pid) FROM pg_stat_replication WHERE usename = 'null9_copy_' || :number;
SELECT pg_sleep(0.5);
SELECT pg_drop_replication_slot(slot_name) FROM pg_replication_slots WHERE slot_name = 'machine_' || :number;
SELECT format('DROP ROLE IF EXISTS %I', 'null9_copy_' || :number) \gexec
EOF
}

add() {
    must_be_main
    finish_new_key
    [ -s secrets/two-factor-key ] || fail "run setup.sh first"
    address=${1:-$(setting NULL9_SPARE_ADDRESS)}
    [ -n "$address" ] || address=$(ip -4 -o addr 2> /dev/null | awk '$2 ~ /^tailscale/ { sub("/.*", "", $4); print $4; exit }')
    [ -n "$address" ] || fail "give the address of this machine in your private network, such as
Tailscale or WireGuard: $0 add 10.8.0.1"
    # In a container, because not every system has the tool for it.
    NULL9_SPARE_ADDRESS=$address docker compose -f compose.yaml -f compose.spare-main.yaml run --rm --no-deps -T \
        --entrypoint "sh /spare-parts.sh check-address $address" spare-door < /dev/null 2> spare-check.log || {
        grep '^Error' spare-check.log >&2 || cat spare-check.log >&2
        rm spare-check.log
        exit 1
    }
    rm spare-check.log
    echo "Whoever has the other machine can read everything that this server can: messages in"
    echo "channels, files, password hashes and the keys of authenticator apps. Not calls or"
    echo "private messages."
    if [ -z "$role" ]; then
        echo "The server is away for a few seconds now. Calls go on."
    fi
    is_yes || fail "nothing was changed"
    prepare
    # Later, this signs who is in charge.
    if [ ! -s secrets/spare-key ]; then
        hex 32 > secrets/new-key
        give secrets/new-key
        mv secrets/new-key secrets/spare-key
    fi
    write_settings ROLE=main "NULL9_SPARE_ADDRESS=$address"
    # Only the database gets a new container. With a changed address, the door does too.
    dc up -d --no-build --wait database > spare/log 2>&1 || { cat spare/log >&2; fail "the database did not start"; }
    make_database
    dc up -d --no-build > spare/log 2>&1 || { cat spare/log >&2; fail "the tunnel did not start"; }

    [ "$(in_spares -c "SELECT count(*) FROM machines WHERE removed_at IS NULL AND joined_at IS NOT NULL")" -lt 4 ] || fail "there are 4 spares already"
    # Left behind when the last try was cut short.
    for number in $(in_spares -c "SELECT number FROM machines WHERE removed_at IS NULL AND joined_at IS NULL"); do
        forget "$number"
    done
    number=$(in_spares -c "INSERT INTO machines (number) SELECT greatest(max(number), 1) + 1 FROM machines RETURNING number")
    password=$(hex 24)
    # Without the last setting, an error would put the password into the log.
    postgres -d postgres -f - <<EOF
SET log_min_error_statement = panic;
CREATE ROLE null9_copy_$number LOGIN REPLICATION CONNECTION LIMIT 5 PASSWORD '$password';
EOF
    if ! let_in "$number" "$password"; then
        stop_joining
        forget "$number"
        fail "no machine joined. Run this again for a new code"
    fi
    printf '%s\n' "$joined" > "spare/tunnel/pins/$number"
    give "spare/tunnel/pins/$number"
    in_spares -c "UPDATE machines SET joined_at = now(), last_seen = now() WHERE number = $number"
    restart_tunnels
    echo "Machine $number is let in, and copies everything now. This machine is number 1."
}

must_know() {
    must_be_main
    if ! is_number "$1" || [ "$role" != main ]; then
        fail "there is no spare $1"
    fi
    [ "$(in_spares -c "SELECT count(*) FROM machines WHERE number = $1")" = 1 ] || fail "there is no spare $1"
}

renew() {
    must_know "$1"
    [ -s "spare/tunnel/pins/$1" ] || fail "spare $1 was removed"
    finish_new_key
    let_in "$1" "" || fail "the machine did not get the new keys. Run this again for a new code"
    echo "Spare $1 has the new keys."
}

# Seals the keys of authenticator apps with a new key. If it is cut short, the next run goes
# on: the server's command takes what is sealed with either key.
finish_new_key() {
    [ -s secrets/new-two-factor-key ] || return 0
    dc stop server > /dev/null 2>&1
    dc run --rm --no-deps -T server reseal-two-factor < secrets/new-two-factor-key 2> spare/log || {
        cat spare/log >&2
        fail "the new two-factor-key is not in use yet, and the server is stopped. Run this again"
    }
    mv secrets/new-two-factor-key secrets/two-factor-key
    dc up -d --no-build > spare/log 2>&1 || { cat spare/log >&2; fail "the server did not start"; }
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
    hex 32 > secrets/new-key
    give secrets/new-key
    mv secrets/new-key secrets/spare-key
    if [ ! -s secrets/new-two-factor-key ]; then
        hex 32 > secrets/new-key
        give secrets/new-key
        mv secrets/new-key secrets/new-two-factor-key
    fi
    if [ -s secrets/link-key ]; then
        echo "The spare also has link-key. A new one ends all links with other servers. To keep the"
        echo "links, press Enter."
        if is_yes; then
            hex 32 > secrets/new-key
            give secrets/new-key
            mv secrets/new-key secrets/link-key
        fi
    fi
    finish_new_key
    others=$(in_spares -c "SELECT number FROM machines WHERE removed_at IS NULL ORDER BY number")
    if [ -n "$others" ]; then
        echo "Spare $1 is shut out. The others need the new keys, or people can't use their"
        echo "authenticator apps there. Run here, one after another:"
        for other in $others; do echo "  $0 renew $other"; done
        return 0
    fi
    # Without a spare, the database goes back to having no network at all.
    rm spare/settings
    role=
    apply_settings
    # Waiting for every part fails with those that have no health check, such as backup-check.
    { dc up -d --no-build --remove-orphans && dc up -d --no-build --wait server; } > spare/log 2>&1 || { cat spare/log >&2; fail "the server did not start"; }
    echo "Spare $1 is shut out. There are no spares now, so the tunnel is off."
}

# --- The spare ---

join() {
    [ "$role" != main ] || fail "this machine is the main one. Run this on the other"
    if [ -z "$role" ]; then
        # Its database gets replaced, so there must be none.
        if docker volume inspect "${project}_database" > /dev/null 2>&1 || [ -n "$(find files -type f 2> /dev/null | head -n 1)" ]; then
            fail "this machine has a Null9 server already, and joining would replace it. If nothing
in it is needed, delete it first: docker compose down --volumes, and what is in files/"
        fi
    fi
    printf 'The code from the main machine: '
    IFS= read -r code || code=
    echo
    IFS=: read -r word address main_pin secret rest <<EOF
$code
EOF
    if [ "$word" != null9 ] || [ -n "$rest" ] ||
        ! printf %s "$address" | grep -Eqx '[0-9]{1,3}(\.[0-9]{1,3}){3}' ||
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
    give -R spare/joining
    echo "The main machine asks before it lets this one in. Compare the fingerprint there with"
    echo "this one, and type yes there only if they are the same:"
    echo
    echo "    $(fingerprint "$(pin_of spare/tunnel/cert.pem)")"
    echo
    result=0
    NULL9_MAIN_ADDRESS=$address docker compose -f compose.yaml -f compose.spare-copy.yaml --profile joining run --rm --no-deps -T \
        spare-ask < /dev/null 2> spare/log || result=$?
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
        fail "the main machine can't be reached at $address, or the code is not valid any more"
    fi
    given() { sed -n "s/^$1=//p" "$answer"; }
    number=$(given number) password=$(given password)
    is_number "$number" || fail "the main machine gave no number"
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
    if [ -z "$password" ]; then
        [ "$role" = copy ] || fail "the code was for a spare that joined before"
        echo "This spare has the new keys."
        return 0
    fi
    printf '%s' "$password" > spare/password
    printf '%s\n' "$main_pin" > spare/tunnel/main-pin
    give spare/tunnel/main-pin
    write_settings ROLE=copy "NULL9_MAIN_ADDRESS=$address" "NULL9_SPARE_NUMBER=$number"
    copy
}

in_copy() { dc run --rm --no-deps -T "$@" < /dev/null; }

copy() {
    [ "$role" = copy ] || fail "this machine is not a spare"
    number=$(setting NULL9_SPARE_NUMBER)
    PGPASSWORD=$(cat spare/password)
    export PGPASSWORD
    main="host=spare-way port=7885 user=null9_copy_$number connect_timeout=5 application_name=machine_$number"
    # Everything in the old copy goes, also if the new one fails.
    dc rm -sf database spare-fetch > /dev/null 2>&1
    dc up -d --no-build spare-way spare-files-way > spare/log 2>&1 || { cat spare/log >&2; fail "the tunnel did not start"; }
    # shellcheck disable=SC2016 # For the shell in there.
    empty() { in_copy --entrypoint sh database -c 'find "$PGDATA" -mindepth 1 -delete; chmod 700 "$PGDATA"'; }
    empty 2> spare/log || { cat spare/log >&2; fail "the old copy could not be deleted"; }
    tries=0
    until in_copy -e PGPASSWORD --entrypoint psql database "$main replication=true" -qAtXc IDENTIFY_SYSTEM > /dev/null 2> spare/log; do
        tries=$((tries + 1))
        if [ "$tries" -ge 20 ]; then
            grep -v Container spare/log >&2 || true
            fail "the main machine does not let this one copy. Is it running, and is this spare still
in the list of ./spare.sh status there? To try again: $0 copy"
        fi
        sleep 2
    done
    # One from last time would be in the way.
    in_copy -e PGPASSWORD --entrypoint psql database "$main replication=true" -qAtXc "DROP_REPLICATION_SLOT machine_$number WAIT" > /dev/null 2>&1 || true
    echo "Copying the database. This can take a while."
    if ! in_copy -e PGPASSWORD --entrypoint pg_basebackup database -d "$main" -D /var/lib/postgresql/data \
        -X stream -C -S "machine_$number" -R -c fast --compress server-zstd:1 2> spare/log; then
        grep -v Container spare/log >&2 || true
        empty 2> /dev/null || true
        fail "the copy was cut short. To try again: $0 copy"
    fi
    { dc up -d --no-build && dc up -d --no-build --wait database; } > spare/log 2>&1 || { cat spare/log >&2; fail "the copy did not start"; }
    tries=0
    until follows; do
        tries=$((tries + 1))
        [ "$tries" -lt 30 ] || fail "the copy is there, but does not follow. See: docker compose logs database"
        sleep 1
    done
    echo "This machine is spare $number now, and follows the main one. Shared files arrive in the"
    echo "next minutes. Look now and then: $0 status"
}

# Not whether it runs: a copy that lost its place runs on and looks fine.
follows() {
    [ "$(postgres -d postgres -c "SELECT count(*) FROM pg_stat_wal_receiver WHERE status = 'streaming' AND pg_is_in_recovery()" < /dev/null 2> /dev/null)" = 1 ]
}

status() {
    case $role in
        '') echo "There is no spare." ;;
        main)
            echo "This is the main machine, number 1. Its spares:"
            in_spares -F ' ' -c "
                SELECT 'Spare ' || number || ': ' || CASE
                    WHEN joined_at IS NULL THEN 'has not joined yet'
                    WHEN s.active THEN 'follows, ' || pg_size_pretty(greatest(pg_current_wal_lsn() - r.flush_lsn, 0)) || ' behind'
                    WHEN dropped_at IS NOT NULL OR s.slot_name IS NULL THEN 'has to copy everything again: run spare.sh copy on it'
                    ELSE 'AWAY since ' || to_char(last_seen, 'YYYY-MM-DD HH24:MI TZ') END
                FROM machines LEFT JOIN pg_replication_slots s ON s.slot_name = 'machine_' || number
                    LEFT JOIN pg_stat_replication r ON r.pid = s.active_pid
                WHERE removed_at IS NULL ORDER BY number"
            ;;
        copy)
            age=$(in_spares -c "SELECT greatest(extract(epoch FROM clock_timestamp() - at), 0)::bigint FROM sign_of_life" 2> /dev/null) ||
                fail "the copy does not run. Start it with: docker compose up -d"
            waiting=$(postgres -d null9 -c "SELECT id FROM files WHERE uploaded" < /dev/null | while read -r id; do
                [ -e "files/${id#"${id%??}"}/$id" ] || echo "$id"
            done | wc -l)
            echo "This machine is spare $(setting NULL9_SPARE_NUMBER)."
            echo "Shared files that are not here yet: $waiting"
            if follows && [ "$age" -le 60 ]; then
                echo "It follows the main machine. The copy is $age seconds old."
            else
                echo "It does NOT follow the main machine. The copy is $((age / 60)) minutes old."
                echo "If ./spare.sh status on the main says so, copy everything again: $0 copy"
                exit 1
            fi
            ;;
    esac
}

if [ "$command" != status ]; then
    mkdir -p spare
    exec 9< spare
    flock -n 9 || fail "spare.sh is already running"
fi
"$command" "$@"
