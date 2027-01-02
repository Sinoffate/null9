-- Deleting many messages at once. Each row is one request, which an app repeats until everything
-- is gone. It holds the numbers so far, and how much an account deleted in the last day.
CREATE TABLE deletions (
    -- Chosen by the app, so that sending again after a lost answer is harmless.
    id uuid PRIMARY KEY,
    server_id uuid NOT NULL REFERENCES servers ON DELETE CASCADE,
    by_id uuid NOT NULL REFERENCES users ON DELETE CASCADE,
    -- Whose messages of the last hours, or the channel of a selection.
    -- Emptied when that is deleted, because the row still counts for the day.
    person_id uuid REFERENCES users ON DELETE SET NULL,
    hours integer,
    channel_id uuid REFERENCES channels ON DELETE SET NULL,
    messages integer NOT NULL DEFAULT 0,
    files integer NOT NULL DEFAULT 0,
    created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX ON deletions (by_id, server_id, created_at);
CREATE INDEX ON deletions (server_id);
CREATE INDEX ON deletions (person_id);
CREATE INDEX ON deletions (channel_id);

ALTER TABLE log ADD COLUMN deletion_id uuid REFERENCES deletions ON DELETE SET NULL;
CREATE UNIQUE INDEX ON log (deletion_id, channel_id) WHERE deletion_id IS NOT NULL;

-- Which messages an entry of the log is about. Never what they said.
CREATE TABLE log_messages (
    log_id uuid NOT NULL REFERENCES log ON DELETE CASCADE,
    message_id uuid NOT NULL,
    PRIMARY KEY (log_id, message_id)
);

-- For an event about many messages of one channel.
ALTER TABLE events ADD COLUMN subject_ids uuid[];

-- Finds what someone wrote lately.
CREATE INDEX messages_written ON messages (author_id, created_at) WHERE deleted_at IS NULL;
