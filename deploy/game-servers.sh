#!/bin/sh
# Shows the group's own game servers in the app, or stops that. See "Show your game servers"
# in docs/self-hosting.md.
set -eu

fail() {
    echo "Error: $1" >&2
    exit 1
}

case "$*" in
    on | off | check) ;;
    *)
        echo "Usage: $0 on      Ask the game servers in game-servers.conf, and show them" >&2
        echo "       $0 check   Ask them once, and say what they answer" >&2
        echo "       $0 off" >&2
        exit 2
        ;;
esac

cd "$(dirname "$0")"
if [ ! -s .env ] || [ ! -d games/players ]; then
    fail "run setup.sh first, as in the steps for updating"
fi
NULL9_USER=$(sed -n 's/^NULL9_USER=//p' .env | tail -n 1)
export NULL9_USER
# Not the server's own compose.yaml, .env or compose.override.yaml.
helper() {
    COMPOSE_PROJECT_NAME='' docker compose --project-name "${NULL9_PROJECT:-null9}-game-servers" \
        --env-file /dev/null -f game-servers.yaml "$@"
}

if [ "$1" = off ]; then
    # Docker Compose wants the file to be there.
    helper down
    rm -f games/players/game-servers.json
    echo "Off. The app no longer shows game servers."
    exit 0
fi

if [ ! -e game-servers.conf ]; then
    cat > game-servers.conf <<'END'
# The game servers that people can see in Null9. Take the # away and change what follows.
# After each change, run ./game-servers.sh on
#
# [friends-world]
# name = Friends' world
# game = Minecraft
# ask = minecraft this-machine:25565
# join = play.example.org:25565
#
# [island]
# name = The island
# ask = valve this-machine:28017
END
    fail "write your game servers into $(pwd -P)/game-servers.conf first, then run this again"
fi
chmod a+r game-servers.conf
docker image inspect "${NULL9_PROJECT:-null9}-server" > /dev/null 2>&1 ||
    fail "start your server first: docker compose up -d"

echo "Asking your game servers. This can take 15 seconds."
helper run --rm -T ask check-game-servers /game-servers.conf < /dev/null ||
    fail "nothing changed. Is game-servers.conf right, and is your server's version new enough?"
[ "$1" = on ] || exit 0
helper up -d --force-recreate
echo
echo "On. Choose in the app which of them a server shows. Run this again after a change to"
echo "game-servers.conf, and after an update of the server."
