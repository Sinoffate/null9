-- Brackets and tables in a channel. Who meets whom follows from how many entrants there are.
CREATE TABLE tournaments (
    id uuid PRIMARY KEY,
    channel_id uuid NOT NULL REFERENCES channels ON DELETE CASCADE,
    title text NOT NULL,
    kind text NOT NULL CHECK (kind IN ('knockout', 'everyone')),
    -- Whoever made it wrote the names in it, so it goes with their account.
    made_by uuid NOT NULL REFERENCES users ON DELETE CASCADE,
    -- Whether players may enter results as well.
    players_report boolean NOT NULL DEFAULT false,
    created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX ON tournaments (channel_id);
CREATE INDEX ON tournaments (made_by);

CREATE TABLE tournament_entrants (
    tournament_id uuid NOT NULL REFERENCES tournaments ON DELETE CASCADE,
    number smallint NOT NULL,
    -- Empty for one person, who is shown with their own name.
    name text,
    PRIMARY KEY (tournament_id, number)
);

-- The members of the server behind an entrant. Whoever leaves the server is forgotten here.
CREATE TABLE tournament_players (
    tournament_id uuid NOT NULL,
    user_id uuid NOT NULL,
    server_id uuid NOT NULL,
    number smallint NOT NULL,
    PRIMARY KEY (tournament_id, user_id),
    FOREIGN KEY (tournament_id, number) REFERENCES tournament_entrants ON DELETE CASCADE,
    FOREIGN KEY (server_id, user_id) REFERENCES members ON DELETE CASCADE
);
CREATE INDEX ON tournament_players (server_id, user_id);

CREATE TABLE tournament_results (
    tournament_id uuid NOT NULL REFERENCES tournaments ON DELETE CASCADE,
    -- Of the match.
    number smallint NOT NULL,
    -- How often it was entered, corrected or taken back.
    version integer NOT NULL,
    -- False once it was taken back.
    is_decided boolean NOT NULL,
    -- The number of an entrant. Empty for a draw.
    winner smallint,
    score_first integer,
    score_second integer,
    PRIMARY KEY (tournament_id, number),
    CHECK ((score_first IS NULL) = (score_second IS NULL)),
    CHECK (is_decided OR num_nonnulls(winner, score_first) = 0)
);
