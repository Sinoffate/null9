-- Someone in here can only read until the time is up. Tied to the account, so that
-- leaving and coming back does not end it.
CREATE TABLE timeouts (
    server_id uuid NOT NULL REFERENCES servers ON DELETE CASCADE,
    user_id uuid NOT NULL REFERENCES users ON DELETE CASCADE,
    given_by uuid REFERENCES users ON DELETE SET NULL,
    reason text NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    until timestamptz NOT NULL,
    PRIMARY KEY (server_id, user_id)
);
CREATE INDEX ON timeouts (user_id);
CREATE INDEX ON timeouts (until);
