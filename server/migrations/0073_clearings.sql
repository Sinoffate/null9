-- Files that someone cleared to save space. The message stays and says so.
CREATE TABLE clearings (
    -- In time order, so that "all up to this one" means something.
    id uuid PRIMARY KEY,
    server_id uuid NOT NULL REFERENCES servers ON DELETE CASCADE,
    -- Empty once their account is deleted.
    cleared_by uuid REFERENCES users ON DELETE SET NULL,
    cleared_at timestamptz NOT NULL DEFAULT now(),
    -- How many went, also if they came back. Limits what one account can clear in a day.
    files integer NOT NULL
);
CREATE INDEX ON clearings (server_id);
CREATE INDEX ON clearings (cleared_by);

-- All of them can be empty, because `hidden_messages` brings rows back from before this.
ALTER TABLE files
    -- No reference: a hidden message can come back after its clearing is forgotten.
    ADD COLUMN clearing_id uuid,
    ADD COLUMN cleared_at timestamptz,
    -- Since when it can't be brought back and takes no space. The row only keeps its name and
    -- size for the message. `uploaded` is false then, because backups and spare servers look for
    -- every uploaded file on the disk.
    ADD COLUMN gone_at timestamptz,
    ADD CONSTRAINT files_cleared CHECK ((clearing_id IS NULL) = (cleared_at IS NULL)),
    ADD CONSTRAINT files_gone CHECK (gone_at IS NULL OR (clearing_id IS NOT NULL AND NOT uploaded));
CREATE INDEX files_in_clearing ON files (clearing_id) WHERE clearing_id IS NOT NULL AND gone_at IS NULL;

-- As before, but a file that is gone from its message counts as not there. The lock makes a
-- file that goes at this moment wait, or this wait for it. Otherwise each could leave the file on
-- the disk to the other.
CREATE OR REPLACE FUNCTION note_unkept_file() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    PERFORM FROM files WHERE id = OLD.file_id FOR SHARE;
    IF NOT EXISTS (
        SELECT FROM files WHERE id = OLD.file_id AND gif_id IS NULL AND gone_at IS NULL
    ) THEN
        INSERT INTO removed_files (id) VALUES (OLD.file_id)
            ON CONFLICT (id) DO UPDATE SET id = excluded.id;
    END IF;
    RETURN NULL;
END $$;
