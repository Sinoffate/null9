-- What the server does so that two people's devices can write to each other directly. The
-- design is in docs/direct-connections.md.

-- Empty until the person has chosen.
ALTER TABLE users ADD COLUMN connect_directly boolean;

-- A message whose contents go directly has a place in the line, with their size and SHA-256
-- instead of them. If they never reach everyone, the place ends.
ALTER TABLE direct_entries ALTER COLUMN data DROP NOT NULL,
    ADD COLUMN sha256 bytea,
    ADD COLUMN size bigint,
    -- What `conversations.last_message` was before this one, for when the place ends.
    ADD COLUMN message_before bigint,
    DROP CONSTRAINT direct_entries_kind_check,
    ADD CHECK (kind IN ('proposal', 'commit', 'message', 'erased', 'ended')),
    ADD CHECK (data IS NOT NULL OR kind = 'ended' OR num_nonnulls(sha256, size) = 2);
CREATE INDEX direct_places ON direct_entries (conversation_id, sent_at)
    WHERE data IS NULL AND kind = 'message';

-- The devices that still need a sealed file. It is deleted once there are none. This table is
-- in backups, because the files are too.
CREATE TABLE file_waits (
    file_id uuid NOT NULL REFERENCES files ON DELETE CASCADE,
    session_id uuid NOT NULL REFERENCES sessions ON DELETE CASCADE,
    PRIMARY KEY (file_id, session_id)
);
CREATE INDEX ON file_waits (session_id);
-- Nobody noted who has the files that were sent before this. Each device says so again.
INSERT INTO file_waits (file_id, session_id)
SELECT f.id, m.session_id FROM files f
JOIN direct_members m ON m.conversation_id = f.conversation_id
JOIN sessions s ON s.id = m.session_id
WHERE f.sent_direct;
