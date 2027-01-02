# shellcheck shell=sh
# What spare.sh and move.sh have in common: both make machines with a number, which look at the
# record of who is in charge. Both read this from the folder that it is in.

here=$(pwd -P)

# In settings.env style, but only for this script and setup.sh.
setting() { [ ! -f spare/settings ] || sed -n "s/^$1=//p" spare/settings; }
number=$(setting NULL9_MACHINE_NUMBER)
# By the record that the Null9 server here keeps.
in_charge() { NULL9_RECORD=spare/takeover/record sh spare-parts.sh in-charge; }

# What setup.sh adds to .env, because it writes that file anew each time. A server that moved has
# only a number. The rest is for the tunnel to spares.
settings() {
    if [ -z "$number" ]; then
        [ ! -s spare/settings ] || echo "Note: the spare from before has to be added again. See docs/self-hosting.md." >&2
        return 0
    fi
    files=$here/compose.yaml:$here/compose.machine.yaml
    [ -z "$(setting NULL9_MACHINE_ADDRESS)" ] || files=$files:$here/compose.spare.yaml
    # Docker reads this one by itself only as long as COMPOSE_FILE is not set.
    for own in compose.override.yaml compose.override.yml; do
        [ ! -f "$own" ] || files=$files:$here/$own
    done
    echo "COMPOSE_FILE='$files'"
    grep '^NULL9_' spare/settings
}

# shellcheck disable=SC2034 # Both scripts use it.
project=${COMPOSE_PROJECT_NAME:-null9}
dc() { docker compose "$@"; }
postgres() { dc exec -T database psql -qAtX -U postgres -v ON_ERROR_STOP=1 "$@"; }
in_spares() { postgres -d spares "$@" < /dev/null; }
hex() { od -An -N "$1" -tx1 /dev/urandom | tr -d ' \n'; }
is_yes() {
    printf 'Type yes to go on: '
    IFS= read -r answer || answer=
    [ "$answer" = yes ]
}
# The containers run as this user.
give() { chown --reference=secrets/livekit-keys.yaml "$@"; }

domain() { sed -n 's/^NULL9_DOMAIN=//p' .env; }
# The private address, the public name, and all public names. A server that only moved has none of
# them.
write_settings() {
    {
        echo "NULL9_MACHINE_NUMBER=$number"
        [ -z "$1" ] || echo "NULL9_MACHINE_ADDRESS=$1"
        [ -z "$2" ] || echo "NULL9_MACHINE_NAME=$2"
        [ -z "$3" ] || echo "NULL9_MACHINE_SITES='$3'"
    } > spare/new-settings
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
# With the parts for spares, also on a machine that has no settings for them.
overlay() {
    NULL9_MACHINE_NUMBER=${number:-0} NULL9_MACHINE_ADDRESS=${address:-none} \
        docker compose -f compose.yaml -f compose.spare.yaml "$@"
}
start() { dc up -d --no-build "$@" > spare/log 2>&1 || { cat spare/log >&2; return 1; }; }
# On a slow disk, Docker's list can still say "running" for a moment after the stop. "up" goes by
# that list, and would leave the container off. So this ends only once the list is right.
stop() {
    dc --profile backups stop "$@" > /dev/null 2>&1
    for _ in $(seq 60); do
        running=$(dc --profile backups ps -q --status running "$@" 2> /dev/null) || running=unknown
        [ -n "$running" ] || return 0
        sleep 1
    done
    return 1
}

# Folders that the containers look into. Nothing in these two is secret, and backups.sh may run as
# someone else.
make_folders() {
    mkdir -p spare/known spare/takeover spare/aside
    chmod 711 spare
    chmod 755 spare/known spare/takeover
    give spare/known spare/takeover spare/aside
}
# Writes down for the Null9 server and the tunnel which machines the database names.
note() {
    overlay run --rm --no-deps -T --entrypoint "sh /spare-parts.sh note" spare-beat < /dev/null > spare/log 2>&1 ||
        { cat spare/log >&2; fail "the list of machines could not be written"; }
}

is_number() { case $1 in '' | 0* | *[!0-9]* | ????*) return 1 ;; esac; }
new_key() {
    [ ! -s "secrets/$1" ] || return 0
    hex 32 > secrets/new-key
    give secrets/new-key
    mv secrets/new-key "secrets/$1"
}

# The database that names the machines.
make_list() {
    known=$(postgres -d postgres -c "SELECT count(*) FROM pg_database WHERE datname = 'spares'" < /dev/null)
    # The first version knew no addresses, so its spares have to join again.
    if [ "$known" = 1 ] && [ "$(in_spares -c "SELECT count(*) FROM pg_attribute WHERE attrelid = to_regclass('machines') AND attname = 'pin'")" = 0 ]; then
        postgres -d postgres -c "DROP DATABASE spares WITH (FORCE)" < /dev/null
        known=0
    fi
    [ "$known" = 1 ] || postgres -d postgres -c "CREATE DATABASE spares" < /dev/null
    postgres -d spares -1 -f - > /dev/null 2>&1 < spares.sql || fail "the database could not be prepared"
}
# All of these were checked, and have no quotes in them.
write_machine() {
    in_spares -c "INSERT INTO machines (number, address, name, pin, last_seen) VALUES ($1, '$2', '$3', '$4', now())
        ON CONFLICT (number) DO UPDATE SET address = excluded.address, name = excluded.name, pin = excluded.pin"
}
