-- The public side of each call's encryption group, so that a restart does not end the
-- call. Holds no call key. Deleted when the call ends, and left out of backups, because
-- an old copy could bring back someone who was removed since.
CREATE TABLE call_groups (
    channel_id uuid PRIMARY KEY REFERENCES channels ON DELETE CASCADE,
    state bytea NOT NULL
);
