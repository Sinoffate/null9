-- What people say about themselves.
ALTER TABLE users ADD COLUMN about text NOT NULL DEFAULT '';

-- Here and not on disk, so that a picture goes together with its account, is in the same
-- backup, and works on servers without file sharing.
CREATE TABLE pictures (
    -- A new picture gets a new id, so apps can keep the ones they have loaded.
    id uuid PRIMARY KEY,
    user_id uuid NOT NULL UNIQUE REFERENCES users ON DELETE CASCADE,
    image bytea NOT NULL
);
-- A PNG is compressed already.
ALTER TABLE pictures ALTER COLUMN image SET STORAGE EXTERNAL;
