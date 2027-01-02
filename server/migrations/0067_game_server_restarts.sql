-- Who asked for the last restart of each game server, and in which server. The same game
-- server can show in several.
CREATE TABLE game_server_restarts (
    game_id text PRIMARY KEY,
    server_id uuid NOT NULL REFERENCES servers ON DELETE CASCADE,
    user_id uuid REFERENCES users ON DELETE SET NULL,
    asked_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX ON game_server_restarts (server_id);
CREATE INDEX ON game_server_restarts (user_id);
