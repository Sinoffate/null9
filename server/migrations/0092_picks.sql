-- Who picks the next game or film in a voice channel. People put themselves on the list. There is
-- no history: only the day of someone's last turn, and what they chose then.
CREATE TABLE picks (
    channel_id uuid NOT NULL,
    user_id uuid NOT NULL,
    server_id uuid NOT NULL,
    -- Whoever has the lowest one has waited longest.
    place bigint NOT NULL,
    -- Both are empty until their first turn. The day is the one where they live.
    last_turn date,
    choice text,
    PRIMARY KEY (channel_id, user_id),
    UNIQUE (channel_id, place),
    FOREIGN KEY (server_id, channel_id) REFERENCES channels (server_id, id) ON DELETE CASCADE,
    -- Whoever leaves the server is forgotten here.
    FOREIGN KEY (server_id, user_id) REFERENCES members ON DELETE CASCADE
);
CREATE INDEX ON picks (server_id, user_id);
