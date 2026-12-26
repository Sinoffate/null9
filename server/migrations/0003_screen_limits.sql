-- The most that people should send when sharing a screen. Empty means no limit.
ALTER TABLE servers
    ADD COLUMN screen_max_height integer CHECK (screen_max_height > 0),
    ADD COLUMN screen_max_fps integer CHECK (screen_max_fps > 0),
    ADD COLUMN screen_max_kbps integer CHECK (screen_max_kbps > 0);
