set -e; cd "$(dirname "$0")"; . ./lib.sh; . ./spare.sh
machine 1; machine 2; certificate 1; certificate 2
dc 1 up -d --wait database 2>&1 | tail -1
allow_copying 1; tunnel_out 1 2
cp "$T/m1/secrets/two-factor-key" "$T/m2/secrets/two-factor-key"
