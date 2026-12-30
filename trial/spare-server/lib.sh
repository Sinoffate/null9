# Helpers for the trial of a spare server. Everything runs in throwaway containers.
# "Machine" 1 and 2 are each one network namespace (a container called pod<n>), which stands
# in for the machine that Null9's containers use with network_mode: host.
T=${T:-/tmp/t}
REPO=${REPO:-/home/user/null9}
PG=$(sed -n 's/^ *image: \(postgres:.*\)/\1/p' "$REPO/deploy/compose.yaml")
GT=ghostunnel/ghostunnel:v1.12.1
ip() { echo "10.77.0.1$1"; }

dc() { # machine, docker compose arguments
    n=$1; shift
    docker compose -p "trial$n" --project-directory "$T/m$n" -f "$T/m$n/compose.yaml" -f "$T/m$n/trial.yaml" "$@"
}
sql() { # machine, query, as the superuser
    dc "$1" exec -T database psql -qAtX -U postgres -d null9 -v ON_ERROR_STOP=1 -c "$2" </dev/null
}
machine() { # number: its files, secrets, networks
    n=$1; d=$T/m$n
    mkdir -p "$d"; cp -r "$REPO"/deploy/* "$d/"
    (cd "$d" && ./setup.sh "main.example" "$(ip "$n")" >/dev/null 2>&1 </dev/null)
    cat > "$d/trial.yaml" <<YAML
services:
  server:
    image: ${SERVER_IMAGE:-null9-server:trial}
    build: !reset null
    network_mode: "container:pod$n"
    environment:
      NULL9_LISTEN: 0.0.0.0:7879
      NULL9_TRUSTED_PROXIES: 10.77.0.1
  database:
    network_mode: !reset null
    networks: [copy]
    command: ["postgres", "-c", "listen_addresses=*", "-c", "log_error_verbosity=terse",
      "-c", "max_wal_senders=5", "-c", "max_replication_slots=5", "-c", "max_slot_wal_keep_size=5GB"]
  livekit:
    network_mode: "container:pod$n"
networks:
  copy: {internal: true, name: copy$n, driver_opts: {com.docker.network.bridge.gateway_mode_ipv4: ${GATEWAY:-isolated}}}
YAML
    docker network inspect tailnet >/dev/null 2>&1 || docker network create --subnet 10.77.0.0/24 --gateway 10.77.0.1 tailnet >/dev/null
    docker run -d --name "pod$n" --network tailnet --ip "$(ip "$n")" --entrypoint sleep "$PG" infinity >/dev/null
}
certificate() { # machine: its own, made there. The key never leaves it.
    mkdir -p "$T/m$1/tunnel"
    openssl req -x509 -newkey ed25519 -nodes -days 3650 -subj "/CN=null9-machine-$1" \
        -addext "subjectAltName=DNS:null9-machine-$1" \
        -keyout "$T/m$1/tunnel/key.pem" -out "$T/m$1/tunnel/cert.pem" 2>/dev/null
    chmod a+r "$T/m$1/tunnel/key.pem"
}
pin() { openssl x509 -in "$T/m$1/tunnel/cert.pem" -noout -pubkey | openssl pkey -pubin -outform der | openssl dgst -sha256 -binary | base64; }
allow_copying() { # machine: the role, and the only rule for the network
    PASS=${PASS:-$(cat "$T/copy-password" 2>/dev/null || { openssl rand -hex 24 | tee "$T/copy-password"; })}
    sql "$1" "CREATE ROLE copier LOGIN REPLICATION PASSWORD '$PASS'"
    dc "$1" exec -T database sh -c 'echo "host replication copier samenet scram-sha-256" >> "$PGDATA/pg_hba.conf"' </dev/null
    sql "$1" "SELECT pg_reload_conf()" >/dev/null
}
tunnel_out() { # main, spare: the main's end. In both networks, and lets in only the spare's key.
    docker create --name "tunnel-main$1" --network "copy$1" -v "$T/m$1/tunnel:/t:ro" --read-only --cap-drop ALL "$GT" \
        --cert /t/cert.pem --key /t/key.pem --min-tls-version TLS1.3 server --listen "0.0.0.0:5433" \
        --target database:5432 --unsafe-target --allow-spki-pin "sha256:$(pin "$2")" >/dev/null
    docker network connect --ip "10.77.0.2$1" tailnet "tunnel-main$1"; docker start "tunnel-main$1" >/dev/null
}
