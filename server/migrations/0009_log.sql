-- Who did what, to whom and when. Holds ids, names and settings, never message text.
CREATE TABLE log (
    -- Ordered by time.
    id uuid PRIMARY KEY,
    server_id uuid NOT NULL REFERENCES servers ON DELETE CASCADE,
    created_at timestamptz NOT NULL DEFAULT now(),
    actor_id uuid REFERENCES users ON DELETE SET NULL,
    action text NOT NULL,
    user_id uuid REFERENCES users ON DELETE SET NULL,
    -- These may name something that has been deleted since.
    role_id uuid,
    channel_id uuid,
    group_id uuid,
    -- Set when a channel or group that nobody was kept out of is deleted. After that,
    -- nobody can check who was allowed to see it.
    was_open boolean NOT NULL DEFAULT false,
    details jsonb NOT NULL
);
CREATE INDEX ON log (server_id, id);
CREATE INDEX ON log (created_at);
CREATE INDEX ON log (actor_id);
CREATE INDEX ON log (user_id);
