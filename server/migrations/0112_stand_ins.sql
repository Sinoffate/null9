-- Whether the app on this device ever said "I'm here". Only an app that does can be used to pick
-- a stand-in.
ALTER TABLE sessions ADD COLUMN says_here boolean NOT NULL DEFAULT false;

-- Who gets a server if its owner is away for long. See docs/stepping-in.md.
CREATE TABLE stand_ins (
    server_id uuid PRIMARY KEY REFERENCES servers ON DELETE CASCADE,
    owner_id uuid NOT NULL REFERENCES users ON DELETE CASCADE,
    stand_in_id uuid NOT NULL,
    -- Asked and not answered yet, waiting for the owner to be away for long enough, or in the
    -- last days before the server changes hands.
    phase text NOT NULL CHECK (phase IN ('asked', 'waiting', 'stepping')),
    -- How long the owner has to be away.
    days integer NOT NULL CHECK (days IN (30, 60, 90)),
    -- The hours in which the server ran since the phase began or, while waiting, since the last
    -- sign of the owner. Never a time.
    hours integer NOT NULL DEFAULT 0,
    -- How the last try to step in ended, and who has seen that.
    ended text CHECK (ended IN ('owner_is_back', 'called_off', 'started_anew')),
    owner_saw boolean NOT NULL DEFAULT true,
    stand_in_saw boolean NOT NULL DEFAULT true,
    -- The data may be from another time, so the owner is asked whether this is still right.
    ask_again boolean NOT NULL DEFAULT false,
    -- Called off by stand_ins_start_anew, and nobody was told yet.
    is_untold boolean NOT NULL DEFAULT false,
    CHECK (owner_id <> stand_in_id),
    -- Whoever is not a member any more can't be it. The server ends it before, and says so.
    FOREIGN KEY (server_id, stand_in_id) REFERENCES members (server_id, user_id) ON DELETE CASCADE
);
CREATE INDEX ON stand_ins (owner_id);
CREATE INDEX ON stand_ins (stand_in_id);

-- The last change of owner that everyone is told of, for 30 days in which the server ran.
CREATE TABLE owner_changes (
    server_id uuid PRIMARY KEY REFERENCES servers ON DELETE CASCADE,
    old_owner_id uuid NOT NULL REFERENCES users ON DELETE CASCADE,
    new_owner_id uuid NOT NULL REFERENCES users ON DELETE CASCADE,
    -- By the host, on the command line. Then there is no way back.
    by_host boolean NOT NULL,
    hours integer NOT NULL DEFAULT 0,
    old_owner_saw boolean NOT NULL DEFAULT false,
    new_owner_saw boolean NOT NULL DEFAULT false,
    way_back_id uuid GENERATED ALWAYS AS (CASE WHEN by_host THEN NULL ELSE old_owner_id END) STORED,
    -- On purpose without a cascade: nothing can remove the old owner past the way back.
    FOREIGN KEY (server_id, way_back_id) REFERENCES members (server_id, user_id)
);
CREATE INDEX ON owner_changes (old_owner_id);
CREATE INDEX ON owner_changes (new_owner_id);

-- For data that may be from another time. A takeover calls it, and deploy/restore.sh does before
-- the server sees a backup.
CREATE FUNCTION stand_ins_start_anew() RETURNS void LANGUAGE sql AS $$
    UPDATE stand_ins SET
        hours = 0,
        -- Also for a question, which the owner may have taken back since the backup.
        ask_again = true,
        ended = CASE phase WHEN 'stepping' THEN 'started_anew' ELSE ended END,
        owner_saw = owner_saw AND phase <> 'stepping',
        stand_in_saw = stand_in_saw AND phase <> 'stepping',
        is_untold = is_untold OR phase = 'stepping',
        phase = CASE phase WHEN 'stepping' THEN 'waiting' ELSE phase END;
    UPDATE owner_changes SET hours = 0;
$$;
