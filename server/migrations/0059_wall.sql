-- Pictures from the channels that people put on the wall of their server. Each is a file of a
-- message, and goes with it.
CREATE TABLE wall (
    file_id uuid PRIMARY KEY REFERENCES files ON DELETE CASCADE,
    -- Empty while the picture is not on the wall.
    put_at timestamptz,
    -- Also empty once their account is deleted.
    put_by uuid REFERENCES users ON DELETE SET NULL,
    -- The person who posted it, or someone in it, took it off. Only the first can put it back.
    -- Who it was is not kept.
    stays_off boolean NOT NULL DEFAULT false CHECK (NOT stays_off OR put_at IS NULL),
    -- The person who posted it knows that it was put up once.
    seen boolean NOT NULL DEFAULT false,
    CHECK (put_by IS NULL OR put_at IS NOT NULL)
);
CREATE INDEX ON wall (put_by);
