-- What people choose for the look of their name and picture. The words come from a fixed list
-- in the server.
ALTER TABLE users ADD COLUMN name_effect text;
ALTER TABLE users ADD COLUMN frame text;

-- The wide picture at the top of a profile. Here and not on disk, like the other pictures.
CREATE TABLE banners (
    -- A new banner gets a new id, so apps can keep the ones they have loaded.
    id uuid PRIMARY KEY,
    user_id uuid NOT NULL UNIQUE REFERENCES users ON DELETE CASCADE,
    image bytea NOT NULL
);
-- A PNG is compressed already.
ALTER TABLE banners ALTER COLUMN image SET STORAGE EXTERNAL;

-- Whether a moderator turned the person's banner off on this server.
ALTER TABLE members ADD COLUMN banner_off boolean NOT NULL DEFAULT false;

-- Turning banners off is a new permission, number 53. Whoever may delete the messages of
-- others (number 9) on the whole server gets it. It can't be set for a single channel.
UPDATE roles SET permissions = permissions | (1::bigint << 53)
    WHERE permissions & (1::bigint << 9) <> 0;
