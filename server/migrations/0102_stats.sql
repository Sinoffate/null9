-- The stats of a group that joined in. Nothing here holds a time of day or a game that one
-- person played for how long.

-- Who joined in. Leaving deletes the row, and with it everything that names the person. Joining
-- again makes a new one, so nothing from before can come back.
CREATE TABLE stats_people (
    id uuid PRIMARY KEY,
    server_id uuid NOT NULL,
    user_id uuid NOT NULL,
    UNIQUE (server_id, user_id),
    FOREIGN KEY (server_id, user_id) REFERENCES members ON DELETE CASCADE
);

-- The time of each of them in calls with others who joined in. A month is its first day.
CREATE TABLE stats_own (
    person_id uuid NOT NULL REFERENCES stats_people ON DELETE CASCADE,
    month date NOT NULL,
    seconds bigint NOT NULL,
    PRIMARY KEY (person_id, month)
);

-- One total for each game, of everyone together.
CREATE TABLE stats_games (
    server_id uuid NOT NULL REFERENCES servers ON DELETE CASCADE,
    month date NOT NULL,
    name text NOT NULL,
    seconds bigint NOT NULL,
    -- The most rows that `stats_players` had for it at once. Someone who leaves and joins in again
    -- is therefore never counted twice.
    players int NOT NULL DEFAULT 0,
    PRIMARY KEY (server_id, month, name)
);

-- Only to count the players of a game, without how long. Deleted at the end of the month, and
-- never sent to anyone.
CREATE TABLE stats_players (
    server_id uuid NOT NULL,
    month date NOT NULL,
    name text NOT NULL,
    person_id uuid NOT NULL REFERENCES stats_people ON DELETE CASCADE,
    PRIMARY KEY (server_id, month, name, person_id),
    FOREIGN KEY (server_id, month, name) REFERENCES stats_games ON DELETE CASCADE
);
CREATE INDEX ON stats_players (person_id);

-- The longest calls of each voice channel.
CREATE TABLE stats_calls (
    id uuid PRIMARY KEY,
    channel_id uuid NOT NULL REFERENCES channels ON DELETE CASCADE,
    -- In which it began.
    month date NOT NULL,
    seconds bigint NOT NULL
);
CREATE INDEX ON stats_calls (channel_id, seconds);

-- Those who were in it and joined in.
CREATE TABLE stats_call_people (
    call_id uuid NOT NULL REFERENCES stats_calls ON DELETE CASCADE,
    person_id uuid NOT NULL REFERENCES stats_people ON DELETE CASCADE,
    PRIMARY KEY (call_id, person_id)
);
CREATE INDEX ON stats_call_people (person_id);
