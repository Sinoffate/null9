-- Who may act on the people with a role, who may hand the role out, and which of its permissions
-- its people may not give to others. The rules are in src/protection.rs and src/role_givers.rs.
ALTER TABLE roles
    -- Empty at first, so that everyone who could give a permission still can.
    ADD COLUMN own_only bigint NOT NULL DEFAULT 0,
    ADD CHECK (own_only & permissions = own_only AND own_only & 1 = 0),
    -- Roles whose people may give this one. Ids of roles that are gone mean nothing.
    ADD COLUMN givers uuid[] NOT NULL DEFAULT '{}',
    -- The roles whose people may do each thing to the people with this one. Null means everyone
    -- who ranks above and has the permission, and an empty list means nobody.
    ADD COLUMN protect_remove uuid[],
    ADD COLUMN protect_time_out uuid[],
    ADD COLUMN protect_mute uuid[],
    ADD COLUMN protect_move uuid[],
    ADD COLUMN protect_whisper uuid[];
