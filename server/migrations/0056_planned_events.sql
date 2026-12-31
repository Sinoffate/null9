-- What people plan to do together: a title, a time and a voice channel. Only people who can see
-- that channel hear of it. The table `events` is something else: it holds what changed.
CREATE TABLE planned_events (
    id uuid PRIMARY KEY,
    server_id uuid NOT NULL REFERENCES servers ON DELETE CASCADE,
    channel_id uuid NOT NULL,
    -- Empty once that person has deleted their account and the event is about to go too.
    made_by uuid REFERENCES users ON DELETE SET NULL,
    -- Chosen by the app, so that sending again after a lost reply is harmless.
    nonce uuid NOT NULL,
    title text NOT NULL,
    words text NOT NULL,
    starts_at timestamptz NOT NULL,
    -- Empty for one that is over 4 hours after its start.
    ends_at timestamptz,
    -- When it was to start before the last change of that.
    old_starts_at timestamptz,
    called_off_at timestamptz,
    called_off_by uuid REFERENCES users ON DELETE SET NULL,
    CHECK (ends_at > starts_at),
    UNIQUE (made_by, nonce),
    UNIQUE (server_id, id),
    FOREIGN KEY (server_id, channel_id) REFERENCES channels (server_id, id) ON DELETE CASCADE
);
CREATE INDEX ON planned_events (server_id, starts_at);
CREATE INDEX ON planned_events (starts_at);
CREATE INDEX ON planned_events (channel_id);
CREATE INDEX ON planned_events (called_off_by);

-- Who comes, with one row for each person. Leaving the server takes them off the list.
CREATE TABLE event_people (
    event_id uuid NOT NULL,
    server_id uuid NOT NULL,
    user_id uuid NOT NULL,
    said_at timestamptz NOT NULL DEFAULT now(),
    wants_reminder boolean NOT NULL DEFAULT true,
    -- The start that they were last reminded of, so that no restart reminds them again.
    reminded_for timestamptz,
    PRIMARY KEY (event_id, user_id),
    FOREIGN KEY (server_id, event_id) REFERENCES planned_events (server_id, id) ON DELETE CASCADE,
    FOREIGN KEY (server_id, user_id) REFERENCES members ON DELETE CASCADE
);
CREATE INDEX ON event_people (server_id, user_id);

-- The newest thing to tell someone about an event they come to.
CREATE TABLE event_notices (
    event_id uuid NOT NULL,
    user_id uuid NOT NULL,
    -- Another one for everything new.
    id uuid NOT NULL UNIQUE,
    kind text NOT NULL CHECK (kind IN ('reminder', 'moved', 'called_off')),
    -- The start that they know, for one that moved.
    old_starts_at timestamptz,
    -- Whether it was given to a device. It waits for the first one that connects.
    told boolean NOT NULL DEFAULT false,
    PRIMARY KEY (event_id, user_id),
    FOREIGN KEY (event_id, user_id) REFERENCES event_people ON DELETE CASCADE,
    CHECK ((kind = 'moved') = (old_starts_at IS NOT NULL))
);
CREATE INDEX ON event_notices (user_id);

-- Whether to remind this person of events at all.
ALTER TABLE users ADD COLUMN event_reminders boolean NOT NULL DEFAULT true;
