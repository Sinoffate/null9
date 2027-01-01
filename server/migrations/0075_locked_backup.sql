-- The sealed copy of someone's private messages, which only their backup code opens. The design
-- is in docs/direct-messages.md, under "The locked backup".

-- Its name does not start with `direct_`, because a backup of this server holds it too.
CREATE TABLE locked_backups (
    user_id uuid PRIMARY KEY REFERENCES users ON DELETE CASCADE,
    -- Goes on after a backup was deleted, so that no app takes a new one for the old one.
    version bigint NOT NULL DEFAULT 0,
    -- Sealed, and empty while there is no backup.
    index bytea,
    updated_at timestamptz NOT NULL DEFAULT now()
);

-- The parts of a backup are files that only their owner can load. `in_backup` is null for every
-- other file, false for a part that no index names yet, and true for one that the index names.
ALTER TABLE files ADD COLUMN in_backup boolean,
    DROP CONSTRAINT files_check,
    ADD CHECK (num_nonnulls(channel_id, conversation_id, in_backup) = 1);
CREATE INDEX files_in_backups ON files (uploader_id) WHERE in_backup IS NOT NULL;
