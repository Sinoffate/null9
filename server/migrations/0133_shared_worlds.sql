-- Save games that a group shares, each for a game on the shelf. Someone takes a world, plays, and
-- gives it back with a new save.
CREATE TABLE worlds (
    id uuid PRIMARY KEY,
    game_id uuid NOT NULL REFERENCES shelf_games ON DELETE CASCADE,
    name text NOT NULL,
    -- The same as for a section: nothing means everyone, and a deleted role stays in the list.
    role_ids uuid[],
    -- Another one when an editor changes it, so that nobody saves over what they have not seen.
    revision uuid NOT NULL DEFAULT gen_random_uuid(),
    -- Another one after every change, also when someone takes it.
    state uuid NOT NULL DEFAULT gen_random_uuid()
);
CREATE INDEX ON worlds (game_id);

-- Saves and copies are files on the shelf, each for one world. `is_save` is set once it is in the
-- world. Before that, it is only for whoever sent it.
--
-- `files_check` stays as it is, because such a file also has a `shelf_of`.
ALTER TABLE files
    ADD COLUMN world_id uuid REFERENCES worlds ON DELETE CASCADE,
    ADD COLUMN is_save boolean NOT NULL DEFAULT false,
    -- What the file has to be when it arrives.
    ADD COLUMN sha256 bytea,
    ADD CONSTRAINT files_world CHECK (
        world_id IS NULL AND NOT is_save
        OR world_id IS NOT NULL AND shelf_of IS NOT NULL AND section_id IS NULL AND sha256 IS NOT NULL);
CREATE INDEX ON files (world_id) WHERE world_id IS NOT NULL;
-- The files of hidden messages are kept as rows, and `is_save` can't be empty.
UPDATE hidden_messages
SET files = (SELECT jsonb_agg(file || '{"is_save": false}') FROM jsonb_array_elements(files) file)
WHERE jsonb_array_length(files) > 0;

-- The last 5 saves and the last 5 copies of each world. Deleting the file deletes the row.
CREATE TABLE world_saves (
    id uuid PRIMARY KEY,
    world_id uuid NOT NULL REFERENCES worlds ON DELETE CASCADE,
    file_id uuid NOT NULL UNIQUE REFERENCES files ON DELETE CASCADE,
    -- Kept beside the world, because someone else had it or it was released.
    is_copy boolean NOT NULL,
    made_by uuid NOT NULL REFERENCES users ON DELETE CASCADE,
    words text NOT NULL,
    -- Without folders.
    file_count integer NOT NULL,
    unpacked_size bigint NOT NULL,
    builds_on uuid REFERENCES world_saves ON DELETE SET NULL,
    made_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    -- Later than `made_at` for one that was made the newest again. The latest of those that are no
    -- copy is what the next person gets.
    newest_since timestamptz NOT NULL
);
CREATE INDEX ON world_saves (world_id, newest_since);
CREATE INDEX ON world_saves (made_by);
CREATE INDEX ON world_saves (builds_on);

-- Who has a world now.
CREATE TABLE world_takes (
    -- Another one each time, so that an app can tell whether it is still the same.
    id uuid PRIMARY KEY,
    world_id uuid NOT NULL UNIQUE REFERENCES worlds ON DELETE CASCADE,
    user_id uuid NOT NULL REFERENCES users ON DELETE CASCADE,
    session_id uuid REFERENCES sessions ON DELETE SET NULL,
    -- The save that they got, or nothing for a new world. It can be gone since, with the account of
    -- whoever made it, so this is no reference.
    base uuid,
    taken_at timestamptz NOT NULL DEFAULT now(),
    reminded_at timestamptz,
    reminder_seen boolean NOT NULL DEFAULT false
);
CREATE INDEX ON world_takes (user_id);
CREATE INDEX ON world_takes (session_id);
CREATE INDEX ON world_takes (taken_at) WHERE reminded_at IS NULL;

-- From whom an editor took a world. Stays until that person takes it again or keeps a copy.
CREATE TABLE world_releases (
    world_id uuid NOT NULL REFERENCES worlds ON DELETE CASCADE,
    user_id uuid NOT NULL REFERENCES users ON DELETE CASCADE,
    released_by uuid REFERENCES users ON DELETE SET NULL,
    released_at timestamptz NOT NULL DEFAULT now(),
    is_seen boolean NOT NULL DEFAULT false,
    PRIMARY KEY (world_id, user_id)
);
CREATE INDEX ON world_releases (user_id);
CREATE INDEX ON world_releases (released_by);
