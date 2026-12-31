-- An event with someone here is a stream that they plan. It goes with their membership, because
-- nobody else can start it.
ALTER TABLE planned_events
    ADD COLUMN streamer_id uuid,
    -- The stream that it became, once that started. It may be deleted by now.
    ADD COLUMN stream_id uuid,
    ADD FOREIGN KEY (server_id, streamer_id) REFERENCES members ON DELETE CASCADE;
CREATE INDEX ON planned_events (server_id, streamer_id);

ALTER TABLE event_notices
    DROP CONSTRAINT event_notices_kind_check,
    ADD CONSTRAINT event_notices_kind_check
        CHECK (kind IN ('reminder', 'moved', 'called_off', 'started'));
