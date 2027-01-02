-- A page for people who have just joined a server. There is none without a row.
CREATE TABLE welcome (
    server_id uuid PRIMARY KEY REFERENCES servers ON DELETE CASCADE,
    is_on boolean NOT NULL,
    words text NOT NULL
);

-- The channels that the page suggests, in this order.
CREATE TABLE welcome_channels (
    server_id uuid NOT NULL REFERENCES welcome ON DELETE CASCADE,
    channel_id uuid PRIMARY KEY REFERENCES channels ON DELETE CASCADE,
    position integer NOT NULL
);
CREATE INDEX ON welcome_channels (server_id);

-- The message of the day. A server has one at most.
CREATE TABLE daily_messages (
    server_id uuid PRIMARY KEY REFERENCES servers ON DELETE CASCADE,
    -- Another one each time someone writes a new message.
    id uuid NOT NULL,
    heading text NOT NULL,
    body text NOT NULL,
    author_id uuid NOT NULL REFERENCES users ON DELETE CASCADE,
    created_at timestamptz NOT NULL DEFAULT now(),
    ends_at timestamptz
);
CREATE INDEX ON daily_messages (author_id);

ALTER TABLE members
    -- Set for those who join while the page is on, until they are done with it.
    ADD COLUMN welcome_due boolean NOT NULL DEFAULT false,
    -- The last message of the day that they saw.
    ADD COLUMN seen_daily_message uuid;

-- Changing both is a new permission, number 55. It follows the one to change the server
-- (number 1) in what a role allows, never allows and keeps for its own people. It can't be set
-- for a single channel, so no role always allows it.
UPDATE roles SET
    permissions = permissions | ((permissions & 2) << 54),
    never = never | ((never & 2) << 54),
    own_only = own_only | ((own_only & 2) << 54)
WHERE (permissions | never) & 2 <> 0;
