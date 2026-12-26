-- What moderators have limited in one voice channel. Tied to the account, so that
-- leaving and coming back lifts nothing.
CREATE TABLE call_limits (
    server_id uuid NOT NULL REFERENCES servers ON DELETE CASCADE,
    channel_id uuid NOT NULL REFERENCES channels ON DELETE CASCADE,
    user_id uuid NOT NULL REFERENCES users ON DELETE CASCADE,
    -- "muted" lasts until someone ends it. "removed" keeps the person out of the call
    -- until it ends or someone lets them back in.
    kind text NOT NULL CHECK (kind IN ('muted', 'removed')),
    set_by uuid REFERENCES users ON DELETE SET NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (channel_id, user_id, kind)
);
CREATE INDEX ON call_limits (server_id, user_id);
CREATE INDEX ON call_limits (user_id);
CREATE INDEX ON call_limits (set_by);
