-- Which of the game servers in the host's own list a server shows its members. The list
-- itself is a file on the machine, so an id here may no longer be in it.
CREATE TABLE game_servers (
    server_id uuid NOT NULL REFERENCES servers ON DELETE CASCADE,
    game_id text NOT NULL,
    PRIMARY KEY (server_id, game_id)
);
