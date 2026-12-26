-- The files themselves are on disk, each named by its id.
CREATE TABLE files (
    id uuid PRIMARY KEY,
    channel_id uuid NOT NULL REFERENCES channels ON DELETE CASCADE,
    uploader_id uuid NOT NULL REFERENCES users ON DELETE CASCADE,
    -- Empty until the message that carries the file is sent.
    message_id uuid REFERENCES messages ON DELETE CASCADE,
    position integer NOT NULL DEFAULT 0,
    name text NOT NULL,
    -- Counts towards the storage limit from the moment it is announced.
    size bigint NOT NULL CHECK (size > 0),
    uploaded boolean NOT NULL DEFAULT false,
    created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX ON files (message_id);
CREATE INDEX ON files (channel_id);
CREATE INDEX files_waiting ON files (uploader_id) WHERE message_id IS NULL;

-- Files to remove from disk. A trigger fills this, so that deleting a message, a
-- channel or a whole server can never leave a file behind, even after a crash.
CREATE TABLE removed_files (
    id uuid PRIMARY KEY
);

CREATE FUNCTION note_removed_file() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    INSERT INTO removed_files (id) VALUES (OLD.id) ON CONFLICT DO NOTHING;
    RETURN NULL;
END $$;

CREATE TRIGGER note_removed_file AFTER DELETE ON files
    FOR EACH ROW EXECUTE FUNCTION note_removed_file();
