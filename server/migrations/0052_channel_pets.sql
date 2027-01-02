-- A creature that lives in a voice channel and grows with every game night. What counts as
-- one is in src/pets.rs. Who was there is never kept.
CREATE TABLE channel_pets (
    channel_id uuid PRIMARY KEY REFERENCES channels (id) ON DELETE CASCADE,
    name text NOT NULL,
    kind text NOT NULL,
    game_nights integer NOT NULL DEFAULT 0 CHECK (game_nights >= 0),
    -- Only to count one a day, also after a restart.
    last_counted_at timestamptz
);
