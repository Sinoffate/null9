-- The highest role that someone had when they left or were removed, so that leaving opens their
-- history to nobody. As in `reports`.
ALTER TABLE log ADD COLUMN rank_role_id uuid REFERENCES roles ON DELETE SET NULL;
CREATE INDEX ON log (rank_role_id) WHERE rank_role_id IS NOT NULL;

-- Older entries only have the names of the roles, the highest first.
UPDATE log l SET rank_role_id = (
    SELECT r.id FROM roles r WHERE r.server_id = l.server_id AND r.name = l.details -> 'roles' ->> 0
    ORDER BY r.position DESC LIMIT 1)
WHERE action IN ('member_left', 'member_kicked', 'member_banned');
