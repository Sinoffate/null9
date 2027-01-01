-- A message with a vote on the game and the time of a game night. Its body has the names of the
-- games, for the search.
CREATE TABLE game_votes (
    message_id uuid PRIMARY KEY REFERENCES messages ON DELETE CASCADE,
    -- Where the event will be. Empty once that channel was deleted.
    channel_id uuid REFERENCES channels ON DELETE SET NULL,
    -- Moves to an earlier time when whoever made it ends it.
    ends_at timestamptz NOT NULL,
    state text NOT NULL DEFAULT 'open' CHECK (state IN ('open', 'tie', 'won', 'no_event')),
    -- Why there is no event.
    reason text CHECK (reason IN ('no_votes', 'too_late', 'cannot_plan')),
    -- Until when a tie can be decided: the first of the times that are left.
    decide_by timestamptz,
    -- The places of what won.
    game smallint,
    time smallint,
    -- Empty again a day after the event, or once it goes in another way.
    event_id uuid REFERENCES planned_events ON DELETE SET NULL,
    CHECK ((state = 'no_event') = (reason IS NOT NULL)),
    CHECK ((state = 'tie') = (decide_by IS NOT NULL)),
    CHECK (state <> 'won' OR (game IS NOT NULL AND time IS NOT NULL))
);
CREATE INDEX ON game_votes (channel_id);
CREATE INDEX ON game_votes (event_id);
CREATE INDEX ON game_votes (ends_at) WHERE state = 'open';
CREATE INDEX ON game_votes (decide_by) WHERE state = 'tie';

CREATE TABLE game_vote_options (
    message_id uuid NOT NULL REFERENCES game_votes ON DELETE CASCADE,
    is_time boolean NOT NULL,
    position smallint NOT NULL,
    game text,
    starts_at timestamptz,
    PRIMARY KEY (message_id, is_time, position),
    CHECK (is_time = (game IS NULL) AND is_time = (starts_at IS NOT NULL))
);

CREATE TABLE game_vote_choices (
    message_id uuid NOT NULL,
    is_time boolean NOT NULL,
    position smallint NOT NULL,
    user_id uuid NOT NULL REFERENCES users ON DELETE CASCADE,
    created_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (message_id, is_time, position, user_id),
    FOREIGN KEY (message_id, is_time, position) REFERENCES game_vote_options ON DELETE CASCADE
);
CREATE INDEX ON game_vote_choices (user_id);

-- The result for those who voted, or a tie for whoever made it.
CREATE TABLE game_vote_notices (
    message_id uuid NOT NULL REFERENCES game_votes ON DELETE CASCADE,
    server_id uuid NOT NULL,
    user_id uuid NOT NULL,
    -- Another one for everything new.
    id uuid NOT NULL UNIQUE,
    kind text NOT NULL CHECK (kind IN ('won', 'tie')),
    made_at timestamptz NOT NULL DEFAULT now(),
    -- Whether it was given to a device. It waits for the first one that connects.
    told boolean NOT NULL DEFAULT false,
    PRIMARY KEY (message_id, user_id),
    FOREIGN KEY (server_id, user_id) REFERENCES members ON DELETE CASCADE
);
CREATE INDEX ON game_vote_notices (server_id, user_id);
CREATE INDEX ON game_vote_notices (user_id);

-- As `poll` there: the games, the times and the result, but not who voted.
ALTER TABLE hidden_messages ADD COLUMN game_vote jsonb;
