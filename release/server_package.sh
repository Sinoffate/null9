#!/bin/sh
# Builds the server and packs it with its deploy files, for updates from the app:
#   release/server_package.sh 0.3.0-test.57 null9-server-linux-x64.tar.gz
# deploy/updater/update.sh installs it. The patch notes must start with the same version.
set -eu

version=$1
out=$(realpath "$2")
cd "$(dirname "$0")/.."
[ "$(sed -n 's/^## \([^ ]*\).*/\1/p' app/CHANGELOG.md | head -n 1)" = "$version" ] || {
    echo "Error: app/CHANGELOG.md does not start with $version" >&2
    exit 1
}

work=$(mktemp -d)
trap 'rm -rf "${work:?}"' EXIT
pack=$work/null9-server
mkdir -p "$pack/deploy"
docker build -t "null9-server:$version" --label "org.opencontainers.image.version=$version" \
    -f server/Dockerfile .
docker save -o "$pack/image.tar" "null9-server:$version"
# When its source was finished, to compare with a server that was built by hand.
git log -1 --format=%ct > "$pack/made"
# Without app-updates.sh and its helper, which an update must never change.
for file in Caddyfile backup.sh backups.sh check.sh clear-files.sh compose.yaml compose.machine.yaml compose.spare.yaml \
    database-setup.sh game-servers.Dockerfile game-servers-restart.sh game-servers.sh game-servers.yaml invite.html \
    livekit.yaml machine.sh move.sh restore.sh setup.sh spare.sh spare-parts.sh spares.sql try-update.sh; do
    cp "deploy/$file" "$pack/deploy/"
done
# For deploy/install.sh alone, which sets up a new server: the helper and what it is built from, in
# the places that app-updates.sh expects. update.sh never looks in here.
mkdir -p "$pack/first/deploy/updater" "$pack/first/app/release-keys"
cp .dockerignore "$pack/first/"
cp app/release-keys/*.pub "$pack/first/app/release-keys/"
cp deploy/app-updates.sh "$pack/first/deploy/"
cp deploy/updater/Dockerfile deploy/updater/compose.yaml deploy/updater/update.sh "$pack/first/deploy/updater/"
tar -C "$work" --owner 0 --group 0 -czf "$out" null9-server
