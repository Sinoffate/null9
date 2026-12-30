-- The most that a role lets its people do. Empty means that the role sets no limit. Of
-- someone's roles that set one, the most generous counts, and the server's own limits hold
-- as well. The rules are in src/role_limits.rs.
ALTER TABLE roles
    ADD COLUMN limit_timeout_minutes bigint CHECK (limit_timeout_minutes > 0),
    ADD COLUMN limit_ban_minutes bigint CHECK (limit_ban_minutes > 0),
    ADD COLUMN limit_file_bytes bigint CHECK (limit_file_bytes > 0),
    ADD COLUMN limit_all_files_bytes bigint CHECK (limit_all_files_bytes > 0),
    ADD COLUMN limit_temporary_channels bigint CHECK (limit_temporary_channels > 0),
    ADD COLUMN limit_invite_uses bigint CHECK (limit_invite_uses > 0),
    ADD COLUMN limit_invite_hours bigint CHECK (limit_invite_hours > 0),
    ADD COLUMN limit_share_height bigint CHECK (limit_share_height > 0),
    ADD COLUMN limit_share_fps bigint CHECK (limit_share_fps > 0),
    ADD COLUMN limit_share_kbps bigint CHECK (limit_share_kbps > 0);

-- When a ban ends by itself. Empty means never, which is so for all from before.
ALTER TABLE bans ADD COLUMN until timestamptz;
