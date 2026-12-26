-- The threads each person follows, and how far they have read in them.
CREATE TABLE thread_follows (
    user_id uuid NOT NULL REFERENCES users ON DELETE CASCADE,
    root_id uuid NOT NULL REFERENCES messages ON DELETE CASCADE,
    seq bigint NOT NULL,
    PRIMARY KEY (user_id, root_id)
);
CREATE INDEX ON thread_follows (root_id);
