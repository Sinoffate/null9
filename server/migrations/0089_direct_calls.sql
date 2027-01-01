-- Calls in private conversations. Both tables are left out of backups, like the others whose name
-- starts with "direct_".

-- The same as call_groups: the public side of each call's encryption group, and no call key.
CREATE TABLE direct_call_groups (
    conversation_id uuid PRIMARY KEY REFERENCES conversations ON DELETE CASCADE,
    state bytea NOT NULL
);

-- Calls that someone did not answer, for each of their devices until it has stored it.
CREATE TABLE direct_missed_calls (
    call_id uuid NOT NULL,
    session_id uuid NOT NULL REFERENCES direct_devices ON DELETE CASCADE,
    conversation_id uuid NOT NULL REFERENCES conversations ON DELETE CASCADE,
    from_id uuid NOT NULL REFERENCES users ON DELETE CASCADE,
    called_at timestamptz NOT NULL,
    -- False while it still rings. A restart of the server ends the ringing.
    is_over boolean NOT NULL DEFAULT false,
    -- They have opened the conversation since, so a phone doesn't show it any more.
    seen boolean NOT NULL DEFAULT false,
    PRIMARY KEY (call_id, session_id)
);
CREATE INDEX ON direct_missed_calls (session_id);
CREATE INDEX ON direct_missed_calls (conversation_id);
CREATE INDEX ON direct_missed_calls (from_id);
