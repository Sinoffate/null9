-- Pictures of a server's own, for messages and reactions.
CREATE TABLE emoji (
    id uuid PRIMARY KEY,
    server_id uuid NOT NULL REFERENCES servers ON DELETE CASCADE,
    name text NOT NULL,
    added_by uuid NOT NULL REFERENCES users ON DELETE CASCADE,
    -- Here and not on disk, like the pictures of people. Empty once it was removed: the row
    -- stays for as long as a reaction needs the name.
    image bytea,
    created_at timestamptz NOT NULL DEFAULT now()
);
-- A PNG is compressed already.
ALTER TABLE emoji ALTER COLUMN image SET STORAGE EXTERNAL;
CREATE UNIQUE INDEX ON emoji (server_id, name) WHERE image IS NOT NULL;
CREATE INDEX ON emoji (server_id);
CREATE INDEX ON emoji (added_by);

-- Which emoji the names in the text stood for when it was sent, by name. Empty without any.
ALTER TABLE messages ADD COLUMN emoji jsonb;

-- Set for an emoji of the server. The column `emoji` then holds the same id.
ALTER TABLE reactions ADD COLUMN custom_id uuid REFERENCES emoji ON DELETE CASCADE;
CREATE INDEX ON reactions (custom_id) WHERE custom_id IS NOT NULL;

-- Adding emoji is a new permission, number 46. Whoever may change the server (number 1)
-- gets it. It can't be set for a single channel.
UPDATE roles SET permissions = permissions | (1::bigint << 46)
    WHERE permissions & (1::bigint << 1) <> 0;
