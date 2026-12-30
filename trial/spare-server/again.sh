# Machine $1 is in charge. The other becomes its spare, from a new copy, over a line with $3 ms.
cd "$(dirname "$0")"; . ./lib.sh; . ./spare.sh; m=$1 s=$2
docker rm -f "tunnel-spare$m" "tunnel-main$s" "tunnel-main$m" >/dev/null 2>&1; dc "$s" rm -sf server >/dev/null 2>&1
docker network connect --ip "$(ip "$s")" tailnet "pod$s" 2>/dev/null
sql "$m" "select pg_drop_replication_slot(slot_name) from pg_replication_slots where not active" >/dev/null
tunnel_out "$m" "$s"; sleep .5; follow "$m" "$s" >/dev/null 2>&1; bash line.sh "$m" "$s" "$3"
for i in $(seq 60); do [ "$(sql "$m" "select count(*) from pg_stat_replication where state='streaming'")" = 1 ] && break; sleep .3; done
sql "$m" "select 'spare: ' || application_name || ' ' || state from pg_stat_replication"
