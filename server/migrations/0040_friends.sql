-- Two people who both said yes. Each pair has one row.
CREATE TABLE friends (
    low uuid NOT NULL REFERENCES users ON DELETE CASCADE,
    high uuid NOT NULL REFERENCES users ON DELETE CASCADE,
    since timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (low, high),
    CHECK (low < high)
);
CREATE INDEX ON friends (high);

CREATE TABLE friend_requests (
    from_id uuid NOT NULL REFERENCES users ON DELETE CASCADE,
    to_id uuid NOT NULL REFERENCES users ON DELETE CASCADE,
    created_at timestamptz NOT NULL DEFAULT now(),
    -- Deleted by the person who was asked, or made while they blocked the other. Whoever
    -- asked still sees it as sent.
    declined boolean NOT NULL DEFAULT false,
    -- Whoever asked took it back after that. The row stays, so that asking again reaches nobody.
    withdrawn boolean NOT NULL DEFAULT false,
    PRIMARY KEY (from_id, to_id),
    CHECK (from_id <> to_id),
    CHECK (declined OR NOT withdrawn)
);
CREATE INDEX ON friend_requests (to_id);
