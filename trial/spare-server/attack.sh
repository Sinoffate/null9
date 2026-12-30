cd "$(dirname "$0")"; . ./lib.sh; PASS=$(cat $T/copy-password)
# What someone at the other end of the tunnel can do. Uses the spare's own noted key.
docker network create probe >/dev/null 2>&1
docker rm -f probe-t >/dev/null 2>&1
docker run -d --name probe-t --network tailnet -v $T/m2/tunnel:/t:ro $GT --cert /t/cert.pem --key /t/key.pem client --listen 0.0.0.0:5433 --unsafe-listen --target 10.77.0.21:5433 --verify-spki-pin "sha256:$(pin 1)" >/dev/null
docker network connect probe probe-t; sleep 1
q() { echo "--- $1"; shift; docker run --rm --network probe -e PGPASSWORD="$PW" -e PGCONNECT_TIMEOUT=5 $PG psql -X "$@" 2>&1 | head -4; }
for u in null9 postgres copier; do for PW in "" "$PASS"; do q "$u on database null9, password: ${PW:+right one of copier}" "host=probe-t port=5433 user=$u dbname=null9" -c 'select 1'; done; done
PW=$PASS
q "copier, logical copying" "host=probe-t port=5433 user=copier dbname=null9 replication=database" -c 'IDENTIFY_SYSTEM'
q "null9, physical copying" "host=probe-t port=5433 user=null9 replication=true" -c 'IDENTIFY_SYSTEM'
R="host=probe-t port=5433 user=copier replication=true"
q "copier, physical copying (allowed)" "$R" -c 'IDENTIFY_SYSTEM'
q "copier runs SQL while copying" "$R" -c 'SELECT * FROM users'
q "copier reads a setting" "$R" -c 'SHOW data_directory'
q "copier makes slots" "$R" -c 'CREATE_REPLICATION_SLOT evil1 PHYSICAL RESERVE_WAL' -c 'CREATE_REPLICATION_SLOT evil2 PHYSICAL RESERVE_WAL'
q "copier drops a slot of another" "$R" -c 'DROP_REPLICATION_SLOT evil1' -c 'DROP_REPLICATION_SLOT evil2'
q "copier has the main write a copy on its own disk" "$R" -c "BASE_BACKUP (TARGET 'server', TARGET_DETAIL '/tmp/x')"
PW=wrong q "copier, wrong password" "$R" -c 'IDENTIFY_SYSTEM'
echo "=== another device in the private network"
openssl req -x509 -newkey ed25519 -nodes -days 9 -subj /CN=null9-machine-2 -addext subjectAltName=DNS:null9-machine-2 -keyout $T/x.key -out $T/x.crt 2>/dev/null
for v in "-tls1_3" "-tls1_3 -cert $T/x.crt -key $T/x.key" "-tls1_2 -cert $T/m2/tunnel/cert.pem -key $T/m2/tunnel/key.pem" "-tls1_3 -cert $T/m2/tunnel/cert.pem -key $T/m2/tunnel/key.pem"; do
  echo "--- openssl $v"; (sleep 2) | timeout 6 openssl s_client -connect 10.77.0.21:5433 $v 2>&1 | grep -E "alert|error:|New, TLS|Verify return" | head -3; done
docker logs tunnel-main1 2>&1 | grep -iE "error|unauth|reject" | tail -3
echo "=== networks"
echo "plain TCP to the tunnel port without TLS:"; docker run --rm --network tailnet -e PGCONNECT_TIMEOUT=4 $PG psql "host=10.77.0.21 port=5433 user=null9 dbname=null9" -c 'select 1' 2>&1 | head -2
DB=$(docker inspect trial1-database-1 --format '{{(index .NetworkSettings.Networks "copy1").IPAddress}}'); echo "database at $DB, from the machine itself:"; timeout 4 bash -c "</dev/tcp/$DB/5432" 2>&1 | tail -1 && echo "code $?"
echo "from another container:"; docker run --rm --network tailnet $PG timeout 4 nc -zv $DB 5432 2>&1 | tail -1; echo "code $?"
echo "database to the outside:"; docker exec trial1-database-1 sh -c 'timeout 4 nc -zv 1.1.1.1 443; ip route; timeout 4 nc -zv 10.77.0.1 22' 2>&1
docker rm -f probe-t >/dev/null; docker network rm probe >/dev/null
