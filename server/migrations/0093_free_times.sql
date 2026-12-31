-- A message that asks when people are free. Its body is what for.
CREATE TABLE free_times (
    message_id uuid PRIMARY KEY REFERENCES messages ON DELETE CASCADE,
    -- One of each for every day that people can choose from, the first day first. Moments, so
    -- that people in other time zones, and a change of the clocks, need no thought here.
    starts_at timestamptz[] NOT NULL,
    half_hours smallint[] NOT NULL,
    -- When the last day is over. The answers go a week later.
    ends_at timestamptz NOT NULL,
    -- What came of it.
    event_id uuid UNIQUE REFERENCES planned_events ON DELETE SET NULL,
    CHECK (cardinality(starts_at) = cardinality(half_hours))
);
CREATE INDEX ON free_times (ends_at);

-- One row for each person who answered. Leaving the server takes it away.
CREATE TABLE free_time_answers (
    message_id uuid NOT NULL REFERENCES free_times ON DELETE CASCADE,
    server_id uuid NOT NULL,
    user_id uuid NOT NULL,
    -- One digit for each half hour of all days: 2 is free, 1 is if need be, 0 is not free.
    marks text NOT NULL,
    -- Another one for every change, so that two devices can't overwrite each other unseen.
    version uuid NOT NULL,
    -- The first time, so that nobody moves in the list.
    answered_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (message_id, user_id),
    FOREIGN KEY (server_id, user_id) REFERENCES members ON DELETE CASCADE
);
CREATE INDEX ON free_time_answers (server_id, user_id);
