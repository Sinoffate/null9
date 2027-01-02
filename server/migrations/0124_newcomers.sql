-- What a server asks of people before they are in. Without a row, it asks nothing.
CREATE TABLE newcomer_checks (
    server_id uuid PRIMARY KEY REFERENCES servers ON DELETE CASCADE,
    has_rules boolean NOT NULL,
    rules text NOT NULL,
    -- Another one each time the rules change, so that nobody accepts what they didn't read.
    rules_id uuid NOT NULL,
    needs_approval boolean NOT NULL,
    -- Empty for none.
    question text NOT NULL,
    wait_minutes integer,
    -- When moderators were last told that someone waits.
    told_at timestamptz
);

-- People who used an invite and are not in yet, and for a while those who were refused. They
-- are no members, so everything that asks for a member keeps them out.
CREATE TABLE newcomers (
    server_id uuid NOT NULL REFERENCES servers ON DELETE CASCADE,
    user_id uuid NOT NULL REFERENCES users ON DELETE CASCADE,
    -- What the invite said. Emptied when they are refused. The invite itself can be gone.
    invite_id uuid,
    invited_by uuid REFERENCES users ON DELETE SET NULL,
    role_id uuid REFERENCES roles ON DELETE SET NULL,
    skips_approval boolean NOT NULL,
    rules_accepted_at timestamptz,
    -- Once a moderator can see them.
    asked_at timestamptz,
    -- As it was when they answered.
    question text NOT NULL DEFAULT '',
    answer text NOT NULL DEFAULT '',
    refused_at timestamptz,
    -- The row counts for nothing after this, and goes within the hour.
    expires_at timestamptz NOT NULL,
    PRIMARY KEY (server_id, user_id)
);
CREATE INDEX ON newcomers (user_id);
CREATE INDEX ON newcomers (invite_id);
CREATE INDEX ON newcomers (invited_by);
CREATE INDEX ON newcomers (role_id);
CREATE INDEX ON newcomers (expires_at);

ALTER TABLE invites
    -- Counts only as long as whoever made it may let people in.
    ADD COLUMN skips_approval boolean NOT NULL DEFAULT false;

ALTER TABLE members
    ADD COLUMN rules_accepted_at timestamptz,
    -- Until then they can only read.
    ADD COLUMN writes_at timestamptz,
    -- Set when they had to wait for a moderator, until their app has told them.
    ADD COLUMN let_in_at timestamptz;
CREATE INDEX ON members (let_in_at) WHERE let_in_at IS NOT NULL;

-- Letting people in is a new permission, number 60. No existing role gets it: an owner or
-- administrator decides who can.
