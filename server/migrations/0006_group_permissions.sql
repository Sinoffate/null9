-- One table for every exception to what roles allow: in a channel or a channel group,
-- for a role or for one person.
CREATE TABLE overrides (
    server_id uuid NOT NULL REFERENCES servers ON DELETE CASCADE,
    channel_id uuid,
    group_id uuid,
    role_id uuid,
    -- Kept when someone leaves, so that coming back does not lift what they were denied.
    user_id uuid REFERENCES users ON DELETE CASCADE,
    allow bigint NOT NULL,
    deny bigint NOT NULL,
    CHECK (num_nonnulls(channel_id, group_id) = 1),
    CHECK (num_nonnulls(role_id, user_id) = 1),
    CHECK (allow & deny = 0),
    CHECK (allow <> 0 OR deny <> 0),
    UNIQUE NULLS NOT DISTINCT (channel_id, group_id, role_id, user_id),
    FOREIGN KEY (server_id, channel_id) REFERENCES channels (server_id, id) ON DELETE CASCADE,
    FOREIGN KEY (server_id, group_id) REFERENCES channel_groups (server_id, id) ON DELETE CASCADE,
    FOREIGN KEY (server_id, role_id) REFERENCES roles (server_id, id) ON DELETE CASCADE
);
CREATE INDEX ON overrides (group_id);
CREATE INDEX ON overrides (server_id, role_id);
CREATE INDEX ON overrides (server_id, user_id);
CREATE INDEX ON overrides (user_id);

INSERT INTO overrides (server_id, channel_id, role_id, allow, deny)
    SELECT server_id, channel_id, role_id, allow, deny FROM channel_overrides
    WHERE allow <> 0 OR deny <> 0;
DROP TABLE channel_overrides;

-- A channel uses its group's overrides, or has its own, never both. Groups have none
-- yet, so letting channels without any follow their group changes nobody's access.
-- The check also stops a group from being deleted while a channel still relies on it.
ALTER TABLE channels ADD COLUMN follows_group boolean NOT NULL DEFAULT false;
UPDATE channels c SET follows_group = true
    WHERE group_id IS NOT NULL AND NOT EXISTS (SELECT FROM overrides WHERE channel_id = c.id);
ALTER TABLE channels ADD CHECK (NOT follows_group OR group_id IS NOT NULL);
