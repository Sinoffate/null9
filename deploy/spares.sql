-- The database "spares", which spare.sh makes and brings up to date. It is apart from the real
-- one, so that backups and restoring leave it alone. The Null9 server's role can read the time in
-- it and call these functions, and nothing else.
REVOKE ALL ON SCHEMA public FROM PUBLIC;
GRANT USAGE ON SCHEMA public TO null9;
-- All machines, also the one in charge. A number is never used twice, so removed ones stay.
CREATE TABLE IF NOT EXISTS machines (
    number int PRIMARY KEY CHECK (number > 0),
    -- In the private network.
    address text NOT NULL,
    -- Where apps find it.
    name text NOT NULL,
    -- The hash of its key for the tunnel.
    pin text NOT NULL,
    joined_at timestamptz NOT NULL DEFAULT now(),
    last_seen timestamptz,
    -- How often the host was told that it is away.
    told int NOT NULL DEFAULT 0,
    -- When it was away for too long. It has to copy everything again.
    dropped_at timestamptz,
    removed_at timestamptz
);
-- The server moved away from it, or to it, with move.sh. It is no spare, so it is marked as removed
-- too. But its records still count, so it stays in the list of the Null9 server.
ALTER TABLE machines ADD COLUMN IF NOT EXISTS moved boolean NOT NULL DEFAULT false;
CREATE SEQUENCE IF NOT EXISTS numbers START 2;
-- One row: the last sign of life of the machine in charge.
CREATE TABLE IF NOT EXISTS sign_of_life (
    is_only boolean PRIMARY KEY DEFAULT true CHECK (is_only),
    at timestamptz NOT NULL,
    -- Names this group of machines in the signed records.
    group_id uuid NOT NULL DEFAULT gen_random_uuid()
);
INSERT INTO sign_of_life (at) VALUES (now()) ON CONFLICT DO NOTHING;
GRANT SELECT ON sign_of_life TO null9;

-- The machine with that number is in charge.
CREATE OR REPLACE FUNCTION beat(self int) RETURNS SETOF text LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp AS $$
DECLARE
    this_moment timestamptz := clock_timestamp();
    before timestamptz;
    pause interval;
    machine record;
    place record;
BEGIN
    SELECT at INTO before FROM public.sign_of_life FOR UPDATE;
    UPDATE public.sign_of_life SET at = this_moment;
    UPDATE public.machines SET last_seen = this_moment WHERE number = self;
    -- While this machine was off, no spare could reach it, so that time doesn't count.
    pause := this_moment - before;
    IF pause > interval '1 minute' THEN
        UPDATE public.machines SET last_seen = least(last_seen + pause, this_moment) WHERE removed_at IS NULL;
    END IF;

    FOR machine IN SELECT * FROM public.machines WHERE number <> self AND removed_at IS NULL ORDER BY number LOOP
        SELECT active, wal_status INTO place FROM pg_replication_slots
            WHERE slot_name = 'machine_' || machine.number;
        IF place.active THEN
            IF machine.told > 0 OR machine.dropped_at IS NOT NULL THEN
                RETURN NEXT format('Spare %s is back.', machine.number);
            END IF;
            UPDATE public.machines SET last_seen = this_moment, told = 0, dropped_at = NULL WHERE number = machine.number;
            CONTINUE;
        END IF;
        -- The place is new, for a spare that is copying everything again. Its time starts now.
        IF machine.dropped_at IS NOT NULL AND place.wal_status IS DISTINCT FROM 'lost' AND place.wal_status IS NOT NULL THEN
            UPDATE public.machines SET last_seen = this_moment, dropped_at = NULL WHERE number = machine.number;
            CONTINUE;
        END IF;
        IF place.wal_status = 'lost' OR (place.wal_status IS NOT NULL AND machine.last_seen < this_moment - interval '7 days') THEN
            PERFORM pg_drop_replication_slot('machine_' || machine.number);
            UPDATE public.machines SET dropped_at = this_moment WHERE number = machine.number;
            RETURN NEXT format('Spare %s was away for too long. Run "spare.sh copy" on it to copy everything again.', machine.number);
        ELSIF machine.told = 0 AND machine.last_seen < this_moment - interval '1 hour'
            OR machine.told = 1 AND machine.last_seen < this_moment - interval '1 day' THEN
            UPDATE public.machines SET told = told + 1 WHERE number = machine.number;
            RETURN NEXT format('Spare %s has been away since %s. What is written now is not on it.',
                machine.number, to_char(machine.last_seen, 'YYYY-MM-DD HH24:MI TZ'));
        END IF;
    END LOOP;

    -- The role for copying can make places of any name. Nobody else needs one here.
    FOR place IN SELECT slot_name FROM pg_replication_slots WHERE NOT active AND NOT temporary AND slot_name NOT IN
        (SELECT 'machine_' || number FROM public.machines WHERE removed_at IS NULL) LOOP
        PERFORM pg_drop_replication_slot(place.slot_name);
        RETURN NEXT 'Dropped a place that belongs to no spare.';
    END LOOP;
END $$;
REVOKE ALL ON FUNCTION beat(int) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION beat(int) TO null9;

-- All machines, for the one with that number. The port is where it reaches the others, through
-- the tunnel. One from or to which the server moved has none.
CREATE OR REPLACE FUNCTION known(self int) RETURNS TABLE (number int, port int, address text, name text, pin text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
    SELECT number, CASE WHEN number <> self AND removed_at IS NULL
            THEN 7890 + (count(*) FILTER (WHERE number <> self AND removed_at IS NULL) OVER (ORDER BY number))::int END,
        address, name, pin
    FROM public.machines WHERE removed_at IS NULL OR moved
$$;
REVOKE ALL ON FUNCTION known(int) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION known(int) TO null9;

-- For the Null9 server of a spare that takes over. PostgreSQL refuses it on a main.
CREATE OR REPLACE FUNCTION promote() RETURNS boolean LANGUAGE sql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp AS 'SELECT pg_promote(true, 60)';
REVOKE ALL ON FUNCTION promote() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION promote() TO null9;

-- On a spare: whether it follows the main right now. As in spare.sh: one that the main is about to
-- refuse says "streaming" too, but got nothing yet.
CREATE OR REPLACE FUNCTION follows() RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp AS
$$ SELECT EXISTS (SELECT FROM pg_stat_wal_receiver WHERE status = 'streaming' AND
    last_msg_send_time <> last_msg_receipt_time) $$;
REVOKE ALL ON FUNCTION follows() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION follows() TO null9;

-- On the main: the spares that follow right now, and whether each has everything up to this
-- place in the log on its disk.
CREATE OR REPLACE FUNCTION copies(place pg_lsn) RETURNS TABLE (number int, has boolean)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
    SELECT substring(usename FROM '^null9_copy_([0-9]+)$')::int, bool_or(flush_lsn >= place)
    FROM pg_stat_replication
    WHERE state = 'streaming' AND usename ~ '^null9_copy_[0-9]+$' GROUP BY usename
$$;
REVOKE ALL ON FUNCTION copies(pg_lsn) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION copies(pg_lsn) TO null9;
