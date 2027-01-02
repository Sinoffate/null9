-- The messages that someone keeps to answer later. Only they ever learn of it, so nothing here
-- says more than which message: no words, and no time.
CREATE TABLE later (
    user_id uuid NOT NULL REFERENCES users ON DELETE CASCADE,
    -- Empty once the message is gone or out of their sight, until they were told how many are.
    -- Messages stay as empty records, so this has to be emptied when one is deleted.
    message_id uuid REFERENCES messages ON DELETE SET NULL,
    -- Counts up for each person, to put the last one first.
    number bigint NOT NULL,
    PRIMARY KEY (user_id, number),
    UNIQUE (user_id, message_id)
);
CREATE INDEX ON later (message_id);

-- Marking something as unread moves `seq` back. This is how far they had read before that, so
-- that a phone doesn't tell them of the same messages again.
ALTER TABLE read_markers ADD COLUMN seen_seq bigint;
ALTER TABLE thread_follows ADD COLUMN seen_seq bigint;
