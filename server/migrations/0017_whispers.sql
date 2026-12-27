ALTER TABLE users ADD COLUMN accepts_whispers boolean NOT NULL DEFAULT true;

-- Those whose whispers someone does not want.
CREATE TABLE whisper_blocks (
    user_id uuid NOT NULL REFERENCES users ON DELETE CASCADE,
    blocked_id uuid NOT NULL REFERENCES users ON DELETE CASCADE,
    PRIMARY KEY (user_id, blocked_id)
);
CREATE INDEX ON whisper_blocks (blocked_id);

-- Whispering is a new permission, number 20. Whoever may speak (number 11) gets it, and
-- whoever was kept from speaking is kept from whispering too.
UPDATE roles SET permissions = permissions | (1::bigint << 20)
    WHERE permissions & (1::bigint << 11) <> 0;
UPDATE overrides SET allow = allow | (1::bigint << 20)
    WHERE allow & (1::bigint << 11) <> 0;
UPDATE overrides SET deny = deny | (1::bigint << 20)
    WHERE deny & (1::bigint << 11) <> 0;
