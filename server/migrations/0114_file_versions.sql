-- New versions of a file. All of them belong to the same message, at the same position there.
-- Both columns can be empty, so that files of messages hidden before this can be shown again.
ALTER TABLE files
    -- Empty for the first one.
    ADD COLUMN version integer CHECK (version > 1),
    -- Empty for the newest, which is the one that the message shows.
    ADD COLUMN replaced_at timestamptz;

-- Set on the line that tells a channel of a new version: `message_id` of the message with the
-- file, `version` and `name`.
ALTER TABLE messages ADD COLUMN new_version jsonb;
CREATE INDEX messages_about_versions ON messages ((new_version->>'message_id'))
    WHERE new_version IS NOT NULL;

-- `version_lines` has those lines for a hidden message with the file, which go with it.
ALTER TABLE hidden_messages ADD COLUMN new_version jsonb, ADD COLUMN version_lines jsonb;
