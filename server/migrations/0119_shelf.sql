-- What a group knows about the games it plays, in sections that can be closed to most people.
--
-- `role_ids` says who may read something: nothing means everyone, and an empty list nobody but
-- those who may edit the shelf. A role that is deleted stays in the list, where nobody has it.
-- That way, deleting a role never opens anything.
CREATE TABLE shelf_games (
    id uuid PRIMARY KEY,
    server_id uuid NOT NULL REFERENCES servers ON DELETE CASCADE,
    name text NOT NULL,
    role_ids uuid[],
    -- Another one after each change, so that nobody saves over what they have not seen.
    revision uuid NOT NULL DEFAULT gen_random_uuid(),
    -- Set for 30 days once it was taken off the shelf.
    deleted_at timestamptz,
    deleted_by uuid REFERENCES users ON DELETE SET NULL
);
CREATE INDEX ON shelf_games (server_id);
CREATE INDEX ON shelf_games (deleted_by);

CREATE TABLE shelf_pictures (
    id uuid PRIMARY KEY,
    game_id uuid NOT NULL UNIQUE REFERENCES shelf_games ON DELETE CASCADE,
    added_by uuid NOT NULL REFERENCES users ON DELETE CASCADE,
    image bytea NOT NULL
);
-- A PNG is compressed already.
ALTER TABLE shelf_pictures ALTER COLUMN image SET STORAGE EXTERNAL;
CREATE INDEX ON shelf_pictures (added_by);

CREATE TABLE shelf_sections (
    id uuid PRIMARY KEY,
    game_id uuid NOT NULL REFERENCES shelf_games ON DELETE CASCADE,
    position integer NOT NULL,
    role_ids uuid[],
    revision uuid NOT NULL DEFAULT gen_random_uuid(),
    deleted_at timestamptz,
    deleted_by uuid REFERENCES users ON DELETE SET NULL
);
CREATE INDEX ON shelf_sections (game_id);
CREATE INDEX ON shelf_sections (deleted_by);

-- What a section says now, and what it said in the last 30 days.
CREATE TABLE shelf_versions (
    id uuid PRIMARY KEY,
    section_id uuid NOT NULL REFERENCES shelf_sections ON DELETE CASCADE,
    -- `shelf::erase` takes these away before an account goes.
    author_id uuid NOT NULL REFERENCES users,
    title text NOT NULL,
    body text NOT NULL,
    -- Addresses and passwords, apart from the text so that apps can cover them.
    fields jsonb NOT NULL,
    file_ids uuid[] NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    -- Empty for the one that counts.
    replaced_at timestamptz,
    -- Never the fields.
    search tsvector NOT NULL GENERATED ALWAYS AS (to_tsvector('simple', title || ' ' || body)) STORED
);
CREATE UNIQUE INDEX ON shelf_versions (section_id) WHERE replaced_at IS NULL;
CREATE INDEX ON shelf_versions (section_id, created_at);
CREATE INDEX ON shelf_versions (author_id);
CREATE INDEX ON shelf_versions (replaced_at) WHERE replaced_at IS NOT NULL;

-- A file is now in a channel, in a conversation, in a locked backup or on the shelf of a server.
ALTER TABLE files DROP CONSTRAINT files_check,
    ADD COLUMN shelf_of uuid REFERENCES servers ON DELETE CASCADE,
    -- Empty until the section is saved with it.
    ADD COLUMN section_id uuid REFERENCES shelf_sections ON DELETE CASCADE,
    ADD CONSTRAINT files_check
        CHECK (num_nonnulls(channel_id, conversation_id, in_backup, shelf_of) = 1),
    ADD CONSTRAINT files_section CHECK (section_id IS NULL OR shelf_of IS NOT NULL);
CREATE INDEX ON files (shelf_of) WHERE shelf_of IS NOT NULL;
CREATE INDEX ON files (section_id) WHERE section_id IS NOT NULL;

-- Editing the shelf is a new permission, number 54. Whoever has it can read every password on
-- the shelf, so no role gets it here. The owner and administrators have it.
