ALTER TABLE users ADD COLUMN do_not_disturb boolean NOT NULL DEFAULT false;

-- How much of a server someone wants to be notified about.
ALTER TABLE members ADD COLUMN notify text NOT NULL DEFAULT 'mentions'
    CHECK (notify IN ('all', 'mentions', 'nothing'));

-- The channels where someone wants something other than in the rest of the server.
CREATE TABLE channel_notify (
    user_id uuid NOT NULL,
    channel_id uuid NOT NULL,
    server_id uuid NOT NULL,
    level text NOT NULL CHECK (level IN ('all', 'mentions', 'nothing')),
    PRIMARY KEY (user_id, channel_id),
    FOREIGN KEY (server_id, user_id) REFERENCES members ON DELETE CASCADE,
    FOREIGN KEY (server_id, channel_id) REFERENCES channels (server_id, id) ON DELETE CASCADE
);
CREATE INDEX ON channel_notify (server_id, channel_id);
CREATE INDEX ON channel_notify (server_id, user_id);
