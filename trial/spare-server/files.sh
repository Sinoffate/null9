# Shared files: a read-only file server beside the main's database, reached through a tunnel of its own.
serve_files() { # main, spare
    docker run -d --name "files$1" --network "copy$1" --network-alias files -v "$T/m$1/files:/files:ro" --read-only --cap-drop ALL \
        --user 65532:65532 -e XDG_DATA_HOME=/tmp -e XDG_CONFIG_HOME=/tmp --tmpfs /tmp --cap-add NET_BIND_SERVICE caddy:2.11.9 caddy file-server --root /files --listen :8080 >/dev/null
    docker create --name "tunnel-files$1" --network "copy$1" -v "$T/m$1/tunnel:/t:ro" --read-only --cap-drop ALL "$GT" --cert /t/cert.pem --key /t/key.pem \
        --min-tls-version TLS1.3 server --listen 0.0.0.0:5434 --target files:8080 --unsafe-target --allow-spki-pin "sha256:$(pin "$2")" >/dev/null
    docker network connect --ip "10.77.0.3$1" tailnet "tunnel-files$1"; docker start "tunnel-files$1" >/dev/null
    docker create --name "tunnel-fetch$2" --network "copy$2" --network-alias mainfiles -v "$T/m$2/tunnel:/t:ro" --read-only --cap-drop ALL "$GT" --cert /t/cert.pem --key /t/key.pem \
        --min-tls-version TLS1.3 client --listen 0.0.0.0:5434 --unsafe-listen --target "10.77.0.3$1:5434" --verify-spki-pin "sha256:$(pin "$1")" >/dev/null
    docker network connect tailnet "tunnel-fetch$2"; docker start "tunnel-fetch$2" >/dev/null
}
fetch_files() { # spare: one round. Only files that its own database names, checked by length.
    sql "$1" "SELECT id, size FROM files WHERE uploaded" | tr '|' ' ' > "$T/named"
    find "$T/m$1/files" -mindepth 2 -maxdepth 2 -type f -printf '%f\n' | sort > "$T/there"
    cut -d' ' -f1 "$T/named" | sort | comm -13 - "$T/there" | while read -r id; do rm -f "$T/m$1/files/${id#"${id%??}"}/$id" && echo "deleted $id"; done
    docker run --rm -i --network "copy$1" -v "$T/m$1/files:/files" "$PG" sh -c 'while read -r id size; do
        d=/files/${id#"${id%??}"}; [ -e "$d/$id" ] && continue; mkdir -p "$d"
        wget -q -O "$d/.new" "http://mainfiles:5434/${id#"${id%??}"}/$id" && [ "$(stat -c %s "$d/.new")" = "$size" ] && mv "$d/.new" "$d/$id" && echo "fetched $id" || { rm -f "$d/.new"; echo "failed $id"; }
    done; chown -R 65532:65532 /files' < "$T/named"
}
