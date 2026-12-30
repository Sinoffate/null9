-- For a while nobody new gets into a server, and only moderators write if it is read-only.
-- Permissions stay as they are: `access` takes writing away while this holds. It ends by
-- itself, because everything compares `until` with the time.
CREATE TABLE lockdowns (
    server_id uuid PRIMARY KEY REFERENCES servers ON DELETE CASCADE,
    started_by uuid REFERENCES users ON DELETE SET NULL,
    until timestamptz NOT NULL,
    read_only boolean NOT NULL
);
CREATE INDEX ON lockdowns (started_by);

-- Starting and ending one is a new permission, number 57. No existing role gets it: an owner or
-- administrator decides who can stop a whole server.
