-- Another kind of second step at sign-in: a certificate on a smart card.
CREATE TABLE certificates (
    id uuid PRIMARY KEY,
    user_id uuid NOT NULL REFERENCES users ON DELETE CASCADE,
    -- Only this part of the certificate, in DER. It decides which kind of signature counts.
    -- Not a secret. Two accounts may have the same one, and don't learn of each other.
    public_key bytea NOT NULL,
    name text NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    last_used_at timestamptz,
    UNIQUE (user_id, public_key)
);
