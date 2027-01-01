-- The text channel in which an event was posted, and its place among the messages there. It is
-- not a message: whoever can't see the event's voice channel must not get it, and so no query
-- for messages may find it.
ALTER TABLE planned_events
    ADD COLUMN posted_in uuid REFERENCES channels ON DELETE SET NULL,
    ADD COLUMN posted_seq bigint;
CREATE INDEX ON planned_events (posted_in);
