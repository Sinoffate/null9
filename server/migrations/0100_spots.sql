-- Spots that people sign up for, such as two healers and a tank, in an ask for players or in an
-- event. Who has one is written beside who is in: a person has one spot at most.
CREATE TABLE spots (
    id uuid PRIMARY KEY,
    message_id uuid REFERENCES player_asks ON DELETE CASCADE,
    event_id uuid REFERENCES planned_events ON DELETE CASCADE,
    -- Whichever of the two it is.
    plan_id uuid NOT NULL GENERATED ALWAYS AS (coalesce(message_id, event_id)) STORED,
    position smallint NOT NULL,
    name text NOT NULL,
    places smallint NOT NULL CHECK (places > 0),
    CHECK (num_nonnulls(message_id, event_id) = 1),
    UNIQUE (message_id, id),
    UNIQUE (event_id, id)
);
CREATE INDEX ON spots (plan_id);

-- A spot that someone has can't be deleted, only together with everything else.
ALTER TABLE player_ask_people ADD COLUMN spot_id uuid,
    ADD FOREIGN KEY (message_id, spot_id) REFERENCES spots (message_id, id);
CREATE INDEX ON player_ask_people (spot_id);
ALTER TABLE event_people ADD COLUMN spot_id uuid,
    ADD FOREIGN KEY (event_id, spot_id) REFERENCES spots (event_id, id);
CREATE INDEX ON event_people (spot_id);

-- Who wants to hear when a spot opens. They need not be in, or come.
CREATE TABLE spot_standbys (
    id uuid PRIMARY KEY,
    server_id uuid NOT NULL,
    user_id uuid NOT NULL,
    message_id uuid REFERENCES player_asks ON DELETE CASCADE,
    event_id uuid REFERENCES planned_events ON DELETE CASCADE,
    plan_id uuid NOT NULL GENERATED ALWAYS AS (coalesce(message_id, event_id)) STORED,
    -- Empty for whoever takes any.
    spot_id uuid REFERENCES spots ON DELETE CASCADE,
    said_at timestamptz NOT NULL DEFAULT now(),
    CHECK (num_nonnulls(message_id, event_id) = 1),
    UNIQUE (plan_id, user_id),
    FOREIGN KEY (server_id, user_id) REFERENCES members ON DELETE CASCADE
);
CREATE INDEX ON spot_standbys (server_id, user_id);
CREATE INDEX ON spot_standbys (user_id);
CREATE INDEX ON spot_standbys (message_id);
CREATE INDEX ON spot_standbys (event_id);
CREATE INDEX ON spot_standbys (spot_id);

-- The spot that opened last for someone who stands by.
CREATE TABLE spot_notices (
    standby_id uuid PRIMARY KEY REFERENCES spot_standbys ON DELETE CASCADE,
    spot_id uuid NOT NULL REFERENCES spots ON DELETE CASCADE,
    -- Another one for everything new.
    id uuid NOT NULL UNIQUE,
    -- Who gave it back. Empty for a new one.
    freed_by uuid REFERENCES users ON DELETE SET NULL,
    -- Whether it was given to a device. It waits for the first one that connects.
    told boolean NOT NULL DEFAULT false
);
CREATE INDEX ON spot_notices (spot_id);
CREATE INDEX ON spot_notices (freed_by);

-- Spots that were saved for a game, for everyone in the server who may ask for players.
CREATE TABLE spot_sets (
    id uuid PRIMARY KEY,
    server_id uuid NOT NULL REFERENCES servers ON DELETE CASCADE,
    game text NOT NULL,
    name text NOT NULL,
    -- A list of `name` and `places`.
    spots jsonb NOT NULL,
    -- Whoever wrote it last. It goes with their account.
    made_by uuid NOT NULL REFERENCES users ON DELETE CASCADE
);
CREATE UNIQUE INDEX ON spot_sets (server_id, lower(game), lower(name));
CREATE INDEX ON spot_sets (made_by);
