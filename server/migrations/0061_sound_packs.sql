-- Sets of the app's own sounds that people share with everyone on a server.
CREATE TABLE sound_packs (
    id uuid PRIMARY KEY,
    server_id uuid NOT NULL REFERENCES servers ON DELETE CASCADE,
    shared_by uuid NOT NULL REFERENCES users ON DELETE CASCADE,
    name text NOT NULL,
    -- As the app wrote it, checked, like the file of a theme.
    file text NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now()
);
-- Sound hardly gets smaller, so don't spend time on trying.
ALTER TABLE sound_packs ALTER COLUMN file SET STORAGE EXTERNAL;
CREATE INDEX ON sound_packs (server_id);
CREATE INDEX ON sound_packs (shared_by);
