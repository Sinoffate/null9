-- One row for each time that a spare took over and this database went on from its copy. See
-- docs/spare-server.md.
CREATE TABLE takeovers (
    term bigint PRIMARY KEY CHECK (term > 0),
    machine integer NOT NULL CHECK (machine > 0),
    at timestamptz NOT NULL,
    -- The main stopped first, so nothing was lost.
    planned boolean NOT NULL,
    -- The last sign of life of the main in the copy.
    copied_until timestamptz NOT NULL,
    -- Everything up to this place in the main's log was in the copy.
    place pg_lsn NOT NULL,
    -- Empty for the command on the machine.
    user_id uuid REFERENCES users ON DELETE SET NULL
);
CREATE INDEX ON takeovers (user_id);
