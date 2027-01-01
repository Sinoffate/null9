-- Slow mode: everyone waits this long between two messages in a channel. 0 is off.
ALTER TABLE channels
    ADD COLUMN slow_mode_seconds integer NOT NULL DEFAULT 0
        CHECK (slow_mode_seconds = 0 OR slow_mode_seconds BETWEEN 5 AND 21600);

-- When someone last wrote in a channel with slow mode, for as long as it can matter. Tied to
-- the account, so that leaving and coming back does not end the wait.
CREATE TABLE slow_mode_writes (
    user_id uuid NOT NULL REFERENCES users ON DELETE CASCADE,
    channel_id uuid NOT NULL REFERENCES channels ON DELETE CASCADE,
    at timestamptz NOT NULL,
    PRIMARY KEY (user_id, channel_id)
);
CREATE INDEX ON slow_mode_writes (channel_id);
