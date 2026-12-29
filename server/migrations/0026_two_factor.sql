-- The optional second step at sign-in: a code from an authenticator app.
CREATE TABLE two_factor (
    user_id uuid PRIMARY KEY REFERENCES users ON DELETE CASCADE,
    -- Encrypted with NULL9_TWO_FACTOR_KEY, which is not in the database.
    sealed_key bytea NOT NULL,
    -- False until the person has shown that their authenticator app has the key.
    is_on boolean NOT NULL DEFAULT false,
    -- The 30 seconds that the last accepted code was for. Only a later code counts.
    last_step bigint NOT NULL DEFAULT 0
);

-- Each works once, in place of a code.
CREATE TABLE recovery_codes (
    user_id uuid NOT NULL REFERENCES two_factor ON DELETE CASCADE,
    code_hash bytea NOT NULL,
    PRIMARY KEY (user_id, code_hash)
);
