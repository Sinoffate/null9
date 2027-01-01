-- Who wants to hear when someone starts to stream. Only the follower is shown this.
CREATE TABLE stream_follows (
    follower_id uuid NOT NULL REFERENCES users ON DELETE CASCADE,
    followed_id uuid NOT NULL REFERENCES users ON DELETE CASCADE,
    -- When the follower was last told, and of which stream. It may be deleted by now.
    told_at timestamptz,
    told_of uuid,
    PRIMARY KEY (follower_id, followed_id),
    CHECK (follower_id <> followed_id)
);
CREATE INDEX ON stream_follows (followed_id);
