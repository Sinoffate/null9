-- What a role always allows, whatever a channel says, and what its people may never do,
-- whatever else allows it. `always` is part of `permissions`, and `never` is not. The rules
-- are in src/layers.rs.
ALTER TABLE roles
    ADD COLUMN always bigint NOT NULL DEFAULT 0,
    ADD COLUMN never bigint NOT NULL DEFAULT 0,
    ADD CHECK (always & permissions = always AND never & permissions = 0),
    -- Not for administrators (0).
    ADD CHECK ((always | never) & 1 = 0);

-- As before, but not for someone with a role that says never. That does not touch
-- administrators.
CREATE OR REPLACE FUNCTION may_use_join_sound(m members) RETURNS boolean
STABLE LANGUAGE sql AS $$
    SELECT EXISTS (SELECT FROM servers s WHERE s.id = m.server_id AND s.owner_id = m.user_id)
        OR (SELECT coalesce(bit_or(r.permissions) & 1 <> 0
                OR bit_or(r.permissions) & ~bit_or(r.never) & (1::bigint << 44) <> 0, false)
            FROM roles r
            WHERE r.server_id = m.server_id
                AND (r.position = 0 OR EXISTS (SELECT FROM member_roles h
                    WHERE h.server_id = m.server_id AND h.user_id = m.user_id
                        AND h.role_id = r.id)))
$$;
