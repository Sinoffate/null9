-- Moving pictures that a server keeps for everyone to choose from. The files themselves are on
-- disk, each named by its id, like the ones that people share.
CREATE TABLE gifs (
    id uuid PRIMARY KEY,
    server_id uuid NOT NULL REFERENCES servers ON DELETE CASCADE,
    name text NOT NULL,
    added_by uuid NOT NULL REFERENCES users ON DELETE CASCADE,
    size integer NOT NULL CHECK (size > 0),
    created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX ON gifs (server_id);
CREATE INDEX ON gifs (added_by);
CREATE TRIGGER note_removed_gif AFTER DELETE ON gifs
    FOR EACH ROW EXECUTE FUNCTION note_removed_file();

-- Set for a file in a message that is one of these. It has no content of its own, so it takes
-- no space. It keeps the id after the GIF was removed, and can't be loaded any more then.
ALTER TABLE files ADD COLUMN gif_id uuid;
CREATE INDEX ON files (gif_id) WHERE gif_id IS NOT NULL;

-- As before, but a report has a copy of its own of a GIF, which has to go while the message is
-- still there.
CREATE OR REPLACE FUNCTION note_unkept_file() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF NOT EXISTS (SELECT FROM files WHERE id = OLD.file_id AND gif_id IS NULL) THEN
        INSERT INTO removed_files (id) VALUES (OLD.file_id)
            ON CONFLICT (id) DO UPDATE SET id = excluded.id;
    END IF;
    RETURN NULL;
END $$;

-- Adding emoji (number 48) covers GIFs, and is now part of the ready-made role for moderators.
-- Roles that can already do the main parts of that role get it: removing members (4), deleting
-- messages (9), muting (14), timeouts (16) and seeing the log (17).
UPDATE roles SET permissions = permissions | (1::bigint << 48)
    WHERE permissions & 213520 = 213520
        -- A test server may have run 0049 already, and a role there can say never.
        AND coalesce((to_jsonb(roles) ->> 'never')::bigint, 0) & (1::bigint << 48) = 0;
