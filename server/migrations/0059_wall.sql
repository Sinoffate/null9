-- Pictures from the channels that people put on the wall of their server. Each is a file of a
-- message, and goes with it.
CREATE TABLE wall (
    file_id uuid PRIMARY KEY REFERENCES files ON DELETE CASCADE,
    -- Empty while the picture is not on the wall.
    put_at timestamptz,
    -- Also empty once their account is deleted.
    put_by uuid REFERENCES users ON DELETE SET NULL,
    -- The person who posted it took it off, and only they can put it back.
    stays_off boolean NOT NULL DEFAULT false CHECK (NOT stays_off OR put_at IS NULL),
    -- Someone in it took it off, and nobody can put it back. Who it was is not kept.
    for_good boolean NOT NULL DEFAULT false CHECK (NOT for_good OR stays_off),
    -- The person who posted it knows that it was put up once.
    seen boolean NOT NULL DEFAULT false,
    CHECK (put_by IS NULL OR put_at IS NOT NULL)
);
CREATE INDEX ON wall (put_by);

-- What has to stay off the wall once a hidden message is shown again. It names nobody.
ALTER TABLE hidden_messages ADD COLUMN wall jsonb;
