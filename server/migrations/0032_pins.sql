-- Messages that are kept easy to find in their channel.
CREATE TABLE pins (
    message_id uuid PRIMARY KEY REFERENCES messages ON DELETE CASCADE,
    channel_id uuid NOT NULL REFERENCES channels ON DELETE CASCADE,
    -- The number of the event that told apps about it. Orders the pins of a channel.
    seq bigint NOT NULL,
    -- Empty once their account is deleted.
    pinned_by uuid REFERENCES users ON DELETE SET NULL,
    pinned_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX ON pins (channel_id, seq);
CREATE INDEX ON pins (pinned_by);

-- Pinning is a new permission, number 45, and part of manage_messages (number 9). Whoever
-- was allowed or denied that gets the same for pinning.
UPDATE roles SET permissions = permissions | (1::bigint << 45)
    WHERE permissions & (1::bigint << 9) <> 0;
UPDATE overrides SET allow = allow | (1::bigint << 45)
    WHERE allow & (1::bigint << 9) <> 0;
UPDATE overrides SET deny = deny | (1::bigint << 45)
    WHERE deny & (1::bigint << 9) <> 0;
