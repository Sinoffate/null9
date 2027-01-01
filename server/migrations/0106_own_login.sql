-- Signing in with the login service of whoever runs the server. See docs/own-login.md.

-- Both ids are compared byte by byte, and neither is ever a name or an email address.
CREATE TABLE login_ties (
    user_id uuid PRIMARY KEY REFERENCES users ON DELETE CASCADE,
    issuer text COLLATE "C" NOT NULL,
    subject text COLLATE "C" NOT NULL,
    tied_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (issuer, subject)
);

-- What each session of a tied account has to ask the login service with.
CREATE TABLE login_renewals (
    session_id uuid PRIMARY KEY REFERENCES sessions ON DELETE CASCADE,
    sealed_token bytea NOT NULL,
    -- What the login service calls this sign-in, for when it says that it ended.
    service_session text COLLATE "C",
    -- When the login service last said yes, at the sign-in or after it.
    confirmed_at timestamptz NOT NULL DEFAULT now(),
    -- The last renewal that worked.
    renewed_at timestamptz,
    next_at timestamptz NOT NULL,
    -- When it answered with an error of its own, within the last minutes.
    server_errors timestamptz[] NOT NULL DEFAULT '{}',
    -- Set when the login service ended this sign-in while the person was proving anew who they
    -- are. If they don't get to it, the session ends then.
    ends_at timestamptz
);
CREATE INDEX ON login_renewals (next_at);

-- A session rests while the login service can't confirm it. Nothing takes a session that has
-- expired, so one that rests counts as that, and this keeps when it really expires.
ALTER TABLE sessions ADD COLUMN resting_until timestamptz,
    ADD COLUMN lasts_until timestamptz NOT NULL
        GENERATED ALWAYS AS (coalesce(resting_until, expires_at)) STORED,
    ADD CONSTRAINT resting_sessions_open_nothing
        CHECK (resting_until IS NULL OR expires_at = '-infinity');
CREATE INDEX ON sessions (lasts_until);

-- So that an app can say why it was signed out. It doesn't say whose session it was.
CREATE TABLE ended_sessions (
    token_hash bytea PRIMARY KEY,
    reason text NOT NULL,
    ended_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX ON ended_sessions (ended_at);

-- From `untie-all`, for tying an account to another login service.
CREATE TABLE tie_codes (
    user_id uuid PRIMARY KEY REFERENCES users ON DELETE CASCADE,
    code_hash bytea NOT NULL UNIQUE,
    expires_at timestamptz NOT NULL
);

-- The login services that went through the test on the command line. Any other stays off.
CREATE TABLE login_services (
    issuer text COLLATE "C" NOT NULL,
    client_id text COLLATE "C" NOT NULL,
    passed_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (issuer, client_id)
);

-- Where a running server leaves what the browser brings back during that test. The code is
-- worth nothing without two secrets that only the test has.
CREATE TABLE login_tests (
    state_hash bytea PRIMARY KEY,
    code text,
    expires_at timestamptz NOT NULL
);
