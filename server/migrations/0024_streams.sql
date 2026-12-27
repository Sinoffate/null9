-- The messages in voice channels that streams and their chats hang from. The title is the
-- text of the message, and it began when the message was sent.
CREATE TABLE streams (
    message_id uuid PRIMARY KEY REFERENCES messages ON DELETE CASCADE,
    channel_id uuid NOT NULL REFERENCES channels ON DELETE CASCADE,
    -- The device that streams. Empty once it has signed out.
    session_id uuid REFERENCES sessions ON DELETE SET NULL,
    ended_at timestamptz
);
CREATE INDEX ON streams (channel_id);
-- A device streams one thing at a time.
CREATE UNIQUE INDEX ON streams (session_id) WHERE ended_at IS NULL;
