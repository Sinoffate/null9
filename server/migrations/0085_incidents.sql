-- "Something broke": a text channel and a voice channel for sorting it out, with a timeline.
CREATE TABLE incidents (
    id uuid PRIMARY KEY,
    server_id uuid NOT NULL,
    -- The text channel. All of this goes with it.
    channel_id uuid NOT NULL UNIQUE,
    opened_by uuid REFERENCES users ON DELETE SET NULL,
    -- So that asking again after a lost answer opens nothing twice.
    nonce uuid NOT NULL,
    in_charge uuid REFERENCES users ON DELETE SET NULL,
    began_at timestamptz NOT NULL DEFAULT now(),
    -- While this is set, nobody can write in the text channel.
    ended_at timestamptz,
    UNIQUE (opened_by, nonce),
    FOREIGN KEY (server_id, channel_id) REFERENCES channels (server_id, id) ON DELETE CASCADE
);
CREATE INDEX ON incidents (server_id, channel_id);
CREATE INDEX ON incidents (in_charge);

-- Their voice channels. Without an incident that is open, one goes once nobody is in it.
CREATE TABLE incident_calls (
    channel_id uuid PRIMARY KEY REFERENCES channels ON DELETE CASCADE,
    incident_id uuid UNIQUE REFERENCES incidents ON DELETE SET NULL,
    last_joined_at timestamptz NOT NULL DEFAULT now()
);

-- Whoever was told of one and has not seen it yet.
CREATE TABLE incident_told (
    incident_id uuid NOT NULL REFERENCES incidents ON DELETE CASCADE,
    user_id uuid NOT NULL REFERENCES users ON DELETE CASCADE,
    PRIMARY KEY (user_id, incident_id)
);
CREATE INDEX ON incident_told (incident_id);

CREATE TABLE incident_entries (
    id uuid PRIMARY KEY,
    incident_id uuid NOT NULL REFERENCES incidents ON DELETE CASCADE,
    -- The server adds all but the last two by itself.
    kind text NOT NULL
        CHECK (kind IN ('opened', 'taken_over', 'ended', 'opened_again', 'message', 'words')),
    at timestamptz NOT NULL DEFAULT now(),
    -- Empty once their account is deleted.
    added_by uuid REFERENCES users ON DELETE SET NULL,
    -- Who was put in charge.
    person_id uuid REFERENCES users ON DELETE SET NULL,
    -- A link and no copy, so that an edit shows and a deleted message leaves nothing here.
    message_id uuid UNIQUE REFERENCES messages ON DELETE CASCADE,
    -- Emptied with the account of whoever typed them.
    words text,
    CHECK ((kind = 'message') = (message_id IS NOT NULL)),
    CHECK ((kind = 'words') = (words IS NOT NULL))
);
CREATE INDEX ON incident_entries (incident_id, at, id);
CREATE INDEX ON incident_entries (added_by);
CREATE INDEX ON incident_entries (person_id);

-- Messages that say how one went. They keep the times when its channel is gone.
CREATE TABLE incident_write_ups (
    message_id uuid PRIMARY KEY REFERENCES messages ON DELETE CASCADE,
    incident_id uuid REFERENCES incidents ON DELETE SET NULL,
    began_at timestamptz NOT NULL,
    ended_at timestamptz NOT NULL
);
CREATE INDEX ON incident_write_ups (incident_id);
