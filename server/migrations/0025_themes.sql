-- Looks for the app that people share with everyone on a server.
CREATE TABLE themes (
    id uuid PRIMARY KEY,
    server_id uuid NOT NULL REFERENCES servers ON DELETE CASCADE,
    shared_by uuid NOT NULL REFERENCES users ON DELETE CASCADE,
    name text NOT NULL,
    -- As the app wrote it, checked. Here and not on disk, like the pictures of people.
    file text NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX ON themes (server_id);
CREATE INDEX ON themes (shared_by);
