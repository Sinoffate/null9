-- Roles that someone holds in one channel or group only. The rules are in src/access.rs.
CREATE TABLE place_roles (
    server_id uuid NOT NULL,
    channel_id uuid,
    group_id uuid,
    user_id uuid NOT NULL,
    role_id uuid NOT NULL,
    CHECK (num_nonnulls(channel_id, group_id) = 1),
    UNIQUE NULLS NOT DISTINCT (channel_id, group_id, user_id, role_id),
    -- Leaving the server ends them, so coming back gives nothing.
    FOREIGN KEY (server_id, user_id) REFERENCES members ON DELETE CASCADE,
    FOREIGN KEY (server_id, role_id) REFERENCES roles (server_id, id) ON DELETE CASCADE,
    FOREIGN KEY (server_id, channel_id) REFERENCES channels (server_id, id) ON DELETE CASCADE,
    FOREIGN KEY (server_id, group_id) REFERENCES channel_groups (server_id, id) ON DELETE CASCADE
);
CREATE INDEX ON place_roles (server_id, user_id);
CREATE INDEX ON place_roles (role_id);
CREATE INDEX ON place_roles (group_id);

-- What whoever makes a temporary channel holds in it. Empty means nothing.
ALTER TABLE servers ADD COLUMN temporary_role_id uuid,
    ADD FOREIGN KEY (id, temporary_role_id) REFERENCES roles (server_id, id)
        ON DELETE SET NULL (temporary_role_id);

-- A channel can now also say who gives roles there (26). Whoever may not change the settings of
-- a channel (2 and 27) may not do that either.
UPDATE overrides SET deny = deny | (1::bigint << 26)
    WHERE deny & ((1::bigint << 2) | (1::bigint << 27)) <> 0;
