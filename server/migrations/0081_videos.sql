-- Videos that people watch together in a voice channel. Each is a stream that no device sends,
-- so its `session_id` is empty. This says which service it is from.
ALTER TABLE streams ADD COLUMN video_from text CHECK (video_from = 'youtube');

-- Where each one is. A row goes away when its video ends, and with it which video it was.
CREATE TABLE videos (
    message_id uuid PRIMARY KEY REFERENCES streams ON DELETE CASCADE,
    youtube_id text NOT NULL CHECK (youtube_id ~ '^[A-Za-z0-9_-]{11}$'),
    -- Whether everyone who watches may pause and skip, or only the person who started it.
    viewers_control boolean NOT NULL,
    playing boolean NOT NULL DEFAULT false,
    -- Where it was at `moved_at`. At most 24 hours.
    position_ms bigint NOT NULL CHECK (position_ms BETWEEN 0 AND 86400000),
    moved_at timestamptz NOT NULL,
    -- Grows with each change, so that a change made from an old state is refused.
    revision bigint NOT NULL DEFAULT 1,
    -- Who made the last change.
    changed_by uuid REFERENCES users ON DELETE SET NULL
);
CREATE INDEX ON videos (changed_by);
