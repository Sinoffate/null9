-- An invite can give a role. Without the role, the invite still lets people in.
ALTER TABLE invites ADD COLUMN role_id uuid REFERENCES roles ON DELETE SET NULL;
CREATE INDEX ON invites (role_id);

-- Sharing files gets a permission of its own (bit 13). It starts out as a copy of
-- send_messages (bit 8), which decided this before, so that nobody's access changes.
UPDATE roles SET permissions = permissions | (1 << 13) WHERE permissions & (1 << 8) <> 0;
UPDATE overrides SET allow = allow | (1 << 13) WHERE allow & (1 << 8) <> 0;
UPDATE overrides SET deny = deny | (1 << 13) WHERE deny & (1 << 8) <> 0;
