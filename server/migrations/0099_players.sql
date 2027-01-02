-- A message that asks who is up for a game. The game is its body.
CREATE TABLE player_asks (
    message_id uuid PRIMARY KEY REFERENCES messages ON DELETE CASCADE,
    -- With the one of whoever asked.
    places smallint NOT NULL,
    -- For one that is for now, when it was sent. It ends 2 hours after this.
    starts_at timestamptz NOT NULL,
    is_for_now boolean NOT NULL,
    state text NOT NULL DEFAULT 'open'
        CHECK (state IN ('open', 'started', 'ended', 'taken_back')),
    started_at timestamptz,
    -- Whether it opens a new temporary channel. If not, people meet in the one that was chosen.
    makes_channel boolean NOT NULL,
    -- Empty for a new one until it starts, and once the channel was deleted.
    channel_id uuid REFERENCES channels ON DELETE SET NULL,
    -- It was full and its time had come, but it had no channel to open.
    needs_channel boolean NOT NULL DEFAULT false,
    -- Whether whoever asked was told that its time has come.
    told_of_time boolean NOT NULL,
    CHECK ((state = 'started') = (started_at IS NOT NULL))
);
CREATE INDEX ON player_asks (channel_id);
CREATE INDEX ON player_asks (starts_at) WHERE state = 'open';

-- Who is in, with one row for each person. Leaving the server gives the place back.
CREATE TABLE player_ask_people (
    message_id uuid NOT NULL REFERENCES player_asks ON DELETE CASCADE,
    server_id uuid NOT NULL,
    user_id uuid NOT NULL,
    said_at timestamptz NOT NULL DEFAULT now(),
    -- The newest thing to tell this person about it, with another id for everything new.
    notice text CHECK (notice IN ('started', 'taken_back', 'time', 'needs_channel')),
    notice_id uuid UNIQUE,
    notice_at timestamptz,
    -- Whether it was given to a device. It waits for the first one that connects.
    told boolean NOT NULL DEFAULT false,
    PRIMARY KEY (message_id, user_id),
    FOREIGN KEY (server_id, user_id) REFERENCES members ON DELETE CASCADE,
    CHECK (num_nulls(notice, notice_id, notice_at) IN (0, 3))
);
CREATE INDEX ON player_ask_people (server_id, user_id);
CREATE INDEX ON player_ask_people (user_id) WHERE notice IS NOT NULL;

-- As `free_times` there: what was asked, but not who was in.
ALTER TABLE hidden_messages ADD COLUMN players jsonb;
