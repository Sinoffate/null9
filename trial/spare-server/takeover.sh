# Machine $1 takes over. Prints how long each step took. KEEP_CALLS=1 leaves saved calls, to see what goes wrong.
cd "$(dirname "$0")"; . ./lib.sh; n=$1
now() { date +%s%3N; }; t0=$(now)
step() { t=$(now); echo "$((t - t0)) ms: $1"; }
echo "copy ends at: $(sql "$n" "select pg_last_wal_replay_lsn() || ', last change ' || coalesce(pg_last_xact_replay_timestamp()::text,'-')")"
sql "$n" "SELECT pg_promote(true, 30)" >/dev/null; step "the database takes changes (timeline $(sql "$n" "select timeline_id from pg_control_checkpoint()"), $(sql "$n" "select pg_walfile_name(pg_current_wal_lsn())"))"
[ -n "${KEEP_CALLS:-}" ] || sql "$n" "DELETE FROM call_groups"; step "saved calls deleted"
[ -z "${JUMP:-}" ] || { sql "$n" "BEGIN; UPDATE servers SET last_event = last_event + 1000000; DELETE FROM events; COMMIT"; step "numbers of events raised, old events deleted"; }
dc "$n" up -d server >/dev/null 2>&1
until curl -s --noproxy '*' -o /dev/null -f "http://$(ip "$n"):7879/healthz"; do sleep 0.05; done; step "Null9 answers"
