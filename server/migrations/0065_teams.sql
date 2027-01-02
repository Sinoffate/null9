-- Voice channels that someone split into teams. Each team has a temporary channel of its own.
CREATE TABLE teams (
    channel_id uuid PRIMARY KEY REFERENCES channels ON DELETE CASCADE,
    -- The channel that its people came from. Without it, a team's channel is an ordinary
    -- temporary one.
    split_from uuid NOT NULL REFERENCES channels ON DELETE CASCADE,
    -- Everyone was asked back, so this one goes as soon as nobody is in it.
    is_ending boolean NOT NULL DEFAULT false,
    CHECK (channel_id <> split_from)
);
CREATE INDEX ON teams (split_from);

-- Who was put into which team, to say who is missing later. It goes with the team.
CREATE TABLE team_people (
    team_id uuid NOT NULL REFERENCES teams ON DELETE CASCADE,
    user_id uuid NOT NULL REFERENCES users ON DELETE CASCADE,
    -- Set while the person is asked whether to move, and afterwards if they never answered:
    -- to the team, or back when that is ending.
    asked_by uuid REFERENCES users ON DELETE SET NULL,
    asked_until timestamptz,
    PRIMARY KEY (team_id, user_id),
    CHECK (asked_by IS NULL OR asked_until IS NOT NULL)
);
CREATE INDEX ON team_people (user_id);
CREATE INDEX ON team_people (asked_by);
