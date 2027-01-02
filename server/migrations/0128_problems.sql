-- What people tell whoever runs the server about faults in Null9. Who may read one is decided in
-- one place, `problems::find`.
CREATE TABLE problems (
    id uuid PRIMARY KEY,
    -- Kept for the limits, to take it back, and so that it goes with the account.
    sender_id uuid NOT NULL REFERENCES users ON DELETE CASCADE,
    -- Whether the host may see who that is. Otherwise no answer says it.
    is_named boolean NOT NULL,
    -- From the app, so that sending again after a lost answer makes no second one.
    nonce uuid NOT NULL,
    did text NOT NULL,
    happened text NOT NULL,
    version text NOT NULL,
    system text NOT NULL,
    log text,
    -- How trying what is new in a version went. Mostly empty.
    results jsonb NOT NULL DEFAULT '[]',
    -- Everything together, in bytes.
    size bigint NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    -- Whether anyone who can host has opened it.
    opened boolean NOT NULL DEFAULT false,
    UNIQUE (sender_id, nonce)
);
CREATE INDEX ON problems (created_at);

-- Here and not on disk, like the pictures in profiles, so that they go with the report at once.
CREATE TABLE problem_pictures (
    problem_id uuid NOT NULL REFERENCES problems ON DELETE CASCADE,
    position integer NOT NULL,
    image bytea NOT NULL,
    PRIMARY KEY (problem_id, position)
);
-- A PNG is compressed already.
ALTER TABLE problem_pictures ALTER COLUMN image SET STORAGE EXTERNAL;

-- A single row, for the whole machine.
CREATE TABLE problem_settings (
    is_only boolean PRIMARY KEY DEFAULT true CHECK (is_only),
    is_on boolean NOT NULL
);
INSERT INTO problem_settings (is_on) VALUES (true);
