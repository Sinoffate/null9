-- People without an account who may join one call, as docs/guests.md describes. They stand
-- in no other table. All of this goes when the pass ends.
CREATE TABLE guest_passes (
    id uuid PRIMARY KEY,
    -- The code itself is only in the link.
    code_hash bytea NOT NULL UNIQUE,
    server_id uuid NOT NULL REFERENCES servers ON DELETE CASCADE,
    channel_id uuid NOT NULL REFERENCES channels ON DELETE CASCADE,
    -- A pass without a maker is over.
    made_by uuid REFERENCES users ON DELETE SET NULL,
    may_speak boolean NOT NULL,
    max_uses integer NOT NULL,
    uses integer NOT NULL DEFAULT 0,
    created_at timestamptz NOT NULL DEFAULT now(),
    expires_at timestamptz NOT NULL,
    -- Since when its guests are in the call without a member.
    alone_since timestamptz
);
CREATE INDEX ON guest_passes (server_id);
CREATE INDEX ON guest_passes (channel_id);
CREATE INDEX ON guest_passes (made_by);

CREATE TABLE guests (
    -- Both are random, and new each time.
    id uuid PRIMARY KEY,
    session_id uuid NOT NULL UNIQUE,
    pass_id uuid NOT NULL REFERENCES guest_passes ON DELETE CASCADE,
    token_hash bytea NOT NULL UNIQUE,
    -- What they typed.
    name text NOT NULL,
    -- By a moderator.
    muted boolean NOT NULL DEFAULT false,
    joined_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX ON guests (pass_id);

-- Inviting guests is a new permission, number 56. At first only the owner and
-- administrators can.
