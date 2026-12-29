-- The sound that someone chose for joining a call. Here and not on disk, like pictures.
CREATE TABLE join_sounds (
    -- A new sound gets a new id, so apps can keep the ones they have loaded.
    id uuid PRIMARY KEY,
    user_id uuid NOT NULL UNIQUE REFERENCES users ON DELETE CASCADE,
    samples bytea NOT NULL
);
ALTER TABLE join_sounds ALTER COLUMN samples SET STORAGE EXTERNAL;

-- Whether a moderator turned the person's sound off on this server.
ALTER TABLE members ADD COLUMN join_sound_off boolean NOT NULL DEFAULT false;
