-- What stands behind the messages of a channel: one of the app's drawings, or a picture.
CREATE TABLE channel_backgrounds (
    channel_id uuid PRIMARY KEY REFERENCES channels ON DELETE CASCADE,
    -- A new background gets a new id, so apps can keep the pictures they have loaded.
    id uuid NOT NULL UNIQUE,
    -- The name of a drawing. The words come from a fixed list in the server.
    scene text,
    -- Here and not on disk, like the other pictures.
    image bytea,
    -- Who chose the picture. It goes with their account. Empty for a drawing.
    set_by uuid REFERENCES users ON DELETE CASCADE,
    CHECK ((scene IS NULL) = (image IS NOT NULL)),
    CHECK ((image IS NULL) = (set_by IS NULL))
);
-- A PNG is compressed already.
ALTER TABLE channel_backgrounds ALTER COLUMN image SET STORAGE EXTERNAL;
CREATE INDEX ON channel_backgrounds (set_by);
