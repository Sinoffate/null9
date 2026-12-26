CREATE TABLE reactions (
    message_id uuid NOT NULL REFERENCES messages ON DELETE CASCADE,
    emoji text NOT NULL,
    user_id uuid NOT NULL REFERENCES users ON DELETE CASCADE,
    created_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (message_id, emoji, user_id)
);
CREATE INDEX ON reactions (user_id);

-- Reacting is a new permission, number 18. Whoever may send messages (number 8) gets it,
-- and whoever was kept from sending messages is kept from reacting too.
UPDATE roles SET permissions = permissions | (1::bigint << 18)
    WHERE permissions & (1::bigint << 8) <> 0;
UPDATE overrides SET allow = allow | (1::bigint << 18)
    WHERE allow & (1::bigint << 8) <> 0;
UPDATE overrides SET deny = deny | (1::bigint << 18)
    WHERE deny & (1::bigint << 8) <> 0;
