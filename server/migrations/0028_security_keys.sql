-- Another kind of second step at sign-in: a security key, such as a YubiKey.
CREATE TABLE security_keys (
    id uuid PRIMARY KEY,
    user_id uuid NOT NULL REFERENCES users ON DELETE CASCADE,
    -- Made by the key for this account alone. It says nothing about the key itself.
    credential_id bytea NOT NULL UNIQUE,
    -- The public key and what else `webauthn-rs` needs to check a signature. Not a secret.
    credential jsonb NOT NULL,
    -- How often the key says it was used. A copy of a key would fall behind. Some keys
    -- don't count, and always say 0.
    counter bigint NOT NULL,
    name text NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    last_used_at timestamptz
);
CREATE INDEX ON security_keys (user_id);

-- They now belong to every kind of second step, not only to an authenticator app.
ALTER TABLE recovery_codes
    DROP CONSTRAINT recovery_codes_user_id_fkey,
    ADD FOREIGN KEY (user_id) REFERENCES users ON DELETE CASCADE;
