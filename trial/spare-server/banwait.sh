# As null9: a change, then ask every 50 ms for up to 5 s whether a spare has it on disk.
. ./lib.sh
docker exec -i trial2-database-1 psql -qAtX -U null9 -d null9 <<'SQL'
\timing on
CREATE TEMP TABLE IF NOT EXISTS x(i int);
select 'without help null9 sees flush_lsn: ' || coalesce((select flush_lsn::text from pg_stat_replication limit 1),'nothing');
UPDATE servers SET name = name;
DO $$ DECLARE want pg_lsn := pg_current_wal_insert_lsn(); t timestamptz := clock_timestamp(); BEGIN
 LOOP EXIT WHEN spare.has(want) OR clock_timestamp() - t > interval '5 s'; PERFORM pg_sleep(0.05); PERFORM pg_stat_clear_snapshot(); END LOOP;
 RAISE NOTICE 'on the spare: %, after % ms', spare.has(want), round(extract(epoch from clock_timestamp()-t)*1000); END $$;
SQL
