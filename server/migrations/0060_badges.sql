-- Badges that a server makes up for its members.
CREATE TABLE badges (
    id uuid PRIMARY KEY,
    server_id uuid NOT NULL REFERENCES servers ON DELETE CASCADE,
    -- For an emoji of the server, the name between colons that it had. It stands in when that
    -- one is removed.
    emoji text NOT NULL,
    custom_id uuid REFERENCES emoji ON DELETE SET NULL,
    name text NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (server_id, id)
);
CREATE UNIQUE INDEX ON badges (server_id, lower(name));
CREATE INDEX ON badges (custom_id);

-- Who was given which. It goes when they leave the server.
CREATE TABLE given_badges (
    server_id uuid NOT NULL,
    badge_id uuid NOT NULL,
    user_id uuid NOT NULL,
    -- Others see only one that is shown. One that the person gave back, or that was taken away,
    -- stays without the other details, so that nobody gives it to them again.
    state text NOT NULL DEFAULT 'waiting'
        CHECK (state IN ('waiting', 'shown', 'hidden', 'returned', 'taken')),
    -- What it was for.
    reason text NOT NULL,
    -- Empty once their account is deleted.
    given_by uuid REFERENCES users ON DELETE SET NULL,
    given_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (badge_id, user_id),
    FOREIGN KEY (server_id, badge_id) REFERENCES badges (server_id, id) ON DELETE CASCADE,
    FOREIGN KEY (server_id, user_id) REFERENCES members ON DELETE CASCADE,
    CHECK (state NOT IN ('returned', 'taken') OR reason = '' AND given_by IS NULL)
);
CREATE INDEX ON given_badges (server_id, user_id);
CREATE INDEX ON given_badges (given_by);

-- Making and giving them is a new permission, number 52. At first only the owner and
-- administrators can.
