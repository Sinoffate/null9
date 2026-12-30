-- The broad permissions lose some parts, which become permissions of their own. Whoever was
-- allowed or denied a broad one gets the same for its parts, so that nobody's access changes.
-- Overrides get only the parts that can be set for a channel or group.
CREATE TEMPORARY TABLE parts (broad bigint, everywhere bigint, in_channels bigint) ON COMMIT DROP;
INSERT INTO parts
    SELECT 1::bigint << broad,
        (SELECT coalesce(bit_or(1::bigint << part), 0) FROM unnest(in_channels || server_only) part),
        (SELECT coalesce(bit_or(1::bigint << part), 0) FROM unnest(in_channels) part)
    FROM (VALUES
        -- manage_channels: make, delete, arrange, sound
        (3, '{22,23,24,25}'::int[], '{}'::int[]),
        -- manage_roles: permissions of a channel, explain; give roles
        (2, '{27,28}', '{26}'),
        -- manage_server: limits for shares, recording switch, away channel, invites
        (1, '{}', '{29,30,31,32}'),
        -- ban_members: view bans, undo bans
        (5, '{}', '{33,34}'),
        -- move_members: take out, join full channels
        (15, '{35,36}', '{}'),
        -- mute_members: turn off join sounds
        (14, '{}', '{37}'),
        -- share_screen: start streams, share sound
        (12, '{38,39}', '{}'),
        -- manage_messages: remove reactions; remove themes
        (9, '{40}', '{41}'),
        -- attach_files: share themes
        (13, '{}', '{42}')) split (broad, in_channels, server_only);

UPDATE roles r SET permissions = permissions
    | (SELECT coalesce(bit_or(everywhere), 0) FROM parts WHERE r.permissions & broad <> 0);
UPDATE overrides o SET
    allow = allow | (SELECT coalesce(bit_or(in_channels), 0) FROM parts WHERE o.allow & broad <> 0),
    deny = deny | (SELECT coalesce(bit_or(in_channels), 0) FROM parts WHERE o.deny & broad <> 0);

-- Until now everyone could record calls (43) and use a join sound (44).
UPDATE roles SET permissions = permissions | (1::bigint << 43) | (1::bigint << 44)
    WHERE position = 0;

-- Whether other people may hear the join sound that this member chose, by the permission of
-- that name (44) or as an administrator (0).
CREATE FUNCTION may_use_join_sound(m members) RETURNS boolean STABLE LANGUAGE sql AS $$
    SELECT EXISTS (SELECT FROM roles r
            WHERE r.server_id = m.server_id AND r.permissions & ((1::bigint << 44) | 1) <> 0
                AND (r.position = 0 OR EXISTS (SELECT FROM member_roles h
                    WHERE h.server_id = m.server_id AND h.user_id = m.user_id
                        AND h.role_id = r.id)))
        OR EXISTS (SELECT FROM servers s WHERE s.id = m.server_id AND s.owner_id = m.user_id)
$$;
