-- The games that people let others compare with their own. Someone without a row shares
-- nothing.
CREATE TABLE shared_games (
    user_id uuid NOT NULL REFERENCES users ON DELETE CASCADE,
    -- The name without what stores write differently, such as capitals and spaces.
    folded text NOT NULL,
    name text NOT NULL,
    -- The number that Steam gives this game, if the app knows it.
    steam_app bigint,
    PRIMARY KEY (user_id, folded)
);
