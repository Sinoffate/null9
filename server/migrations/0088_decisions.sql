-- What people in a text channel agreed on. Each one started as a message.
CREATE TABLE decisions (
    id uuid PRIMARY KEY,
    channel_id uuid NOT NULL REFERENCES channels ON DELETE CASCADE,
    -- The number of the event that told apps about it. Orders the decisions of a channel.
    seq bigint NOT NULL,
    -- The message, until it is deleted. Messages stay as empty records, so this has to be
    -- emptied then.
    message_id uuid UNIQUE REFERENCES messages,
    -- What whoever marked it wrote about it. Often empty. It goes with their account.
    line text NOT NULL,
    -- The line has words from that message, and goes with it.
    is_copied boolean NOT NULL,
    -- Empty once their account is deleted.
    marked_by uuid REFERENCES users ON DELETE SET NULL,
    marked_at timestamptz NOT NULL DEFAULT now(),
    -- The newer decision that holds instead of this one.
    replaced_by uuid UNIQUE REFERENCES decisions ON DELETE SET NULL,
    CHECK (message_id IS NOT NULL OR NOT is_copied)
);
CREATE INDEX ON decisions (channel_id, seq);
CREATE INDEX ON decisions (marked_by);
