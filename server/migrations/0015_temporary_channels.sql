-- Voice channels that go away by themselves once nobody has been in them for a while.
CREATE TABLE temporary_channels (
    channel_id uuid PRIMARY KEY REFERENCES channels ON DELETE CASCADE,
    -- May rename the channel and set how many people fit, and nothing more.
    made_by uuid REFERENCES users ON DELETE SET NULL,
    -- Empty means no limit.
    max_people integer CHECK (max_people > 0),
    -- When someone was last let in, so that it does not go while they connect.
    last_joined_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX ON temporary_channels (made_by);
