-- Numbers that people in a channel count together, such as deaths or wins. There is no
-- history: only the number as it is now, and who changed it last.
CREATE TABLE counters (
    -- In the order in which they were added.
    id uuid PRIMARY KEY,
    channel_id uuid NOT NULL REFERENCES channels ON DELETE CASCADE,
    name text NOT NULL,
    number integer NOT NULL CHECK (number BETWEEN 0 AND 999999),
    -- Empty once their account is deleted.
    changed_by uuid REFERENCES users ON DELETE SET NULL
);
CREATE INDEX ON counters (channel_id);
CREATE INDEX ON counters (changed_by);

-- The counter that apps draw over a running stream. Goes when the stream ends.
CREATE TABLE stream_counters (
    message_id uuid PRIMARY KEY REFERENCES streams ON DELETE CASCADE,
    counter_id uuid NOT NULL REFERENCES counters ON DELETE CASCADE,
    corner text NOT NULL
        CHECK (corner IN ('top_left', 'top_right', 'bottom_left', 'bottom_right'))
);
CREATE INDEX ON stream_counters (counter_id);
