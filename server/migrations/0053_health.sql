-- How the machine did, every ten minutes for the last 7 days. Nothing here is about a person.
-- A number is missing where the server couldn't tell.
CREATE TABLE health (
    at timestamptz PRIMARY KEY DEFAULT now(),
    -- In bytes.
    files_free bigint,
    database_free bigint,
    memory_free bigint,
    -- In percent.
    processor_used real,
    -- In bytes a second.
    sent bigint,
    received bigint,
    -- The most at once.
    people int NOT NULL,
    streams int NOT NULL
);

-- What the host was warned about, until it is fine again. Kept so that a restart doesn't
-- repeat a warning.
CREATE TABLE health_warnings (
    about text PRIMARY KEY CHECK (about IN ('files', 'database', 'memory', 'upload')),
    id uuid NOT NULL,
    level text NOT NULL CHECK (level IN ('watch', 'act')),
    at timestamptz NOT NULL
);
