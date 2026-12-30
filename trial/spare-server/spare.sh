# Machine $2 becomes the spare of machine $1.
follow() { # main, spare
    m=$1 s=$2 PASS=$(cat "$T/copy-password")
    docker network inspect "copy$s" >/dev/null 2>&1 || dc "$s" create database >/dev/null 2>&1
    docker rm -f "tunnel-spare$s" >/dev/null 2>&1
    docker create --name "tunnel-spare$s" --network "copy$s" --network-alias main -v "$T/m$s/tunnel:/t:ro" --read-only --cap-drop ALL "$GT" \
        --cert /t/cert.pem --key /t/key.pem --min-tls-version TLS1.3 client --listen 0.0.0.0:5433 --unsafe-listen \
        --target "10.77.0.2$m:5433" --verify-spki-pin "sha256:$(pin "$m")" >/dev/null
    docker network connect tailnet "tunnel-spare$s"; docker start "tunnel-spare$s" >/dev/null
    dc "$s" rm -sf database >/dev/null 2>&1; docker volume rm "trial${s}_database" >/dev/null 2>&1
    dc "$s" create database >/dev/null 2>&1
    dc "$s" run --rm -T --no-deps --entrypoint sh database -c \
        "PGPASSWORD=$PASS pg_basebackup -d 'host=main port=5433 user=copier application_name=machine$s' -D \$PGDATA -X stream -C -S machine$s -R -c fast" </dev/null || return 1
    dc "$s" up -d --wait database 2>&1 | tail -1
}
