-- The countdown of a voice channel. Each app counts down by itself, by this server's clock.
CREATE TABLE timers (
    -- The one that was split, when there are teams.
    channel_id uuid PRIMARY KEY REFERENCES channels ON DELETE CASCADE,
    -- It ends when that person deletes their account, because the name is their words.
    started_by uuid NOT NULL REFERENCES users ON DELETE CASCADE,
    name text NOT NULL,
    started_at timestamptz NOT NULL,
    round_seconds integer NOT NULL,
    break_seconds integer NOT NULL,
    rounds integer NOT NULL,
    ends_at timestamptz NOT NULL,
    -- Kept for a moment, so that apps can say who it was.
    stopped_by uuid REFERENCES users ON DELETE SET NULL,
    stopped_at timestamptz
);
CREATE INDEX ON timers (started_by);
CREATE INDEX ON timers (stopped_by);
