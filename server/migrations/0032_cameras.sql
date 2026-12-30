-- Cameras (45) are a new permission. At first it goes to whoever may share a screen (12), so a
-- channel that lets nobody show pictures stays that way.
UPDATE roles SET permissions = permissions | (1::bigint << 45)
    WHERE permissions & (1::bigint << 12) <> 0;
UPDATE overrides SET
    allow = allow | CASE WHEN allow & (1::bigint << 12) <> 0 THEN 1::bigint << 45 ELSE 0 END,
    deny = deny | CASE WHEN deny & (1::bigint << 12) <> 0 THEN 1::bigint << 45 ELSE 0 END
    WHERE (allow | deny) & (1::bigint << 12) <> 0;

-- How many cameras may be on in one call, and the height of their pictures. The media server
-- sends each camera to everyone else in the call.
ALTER TABLE servers
    ADD COLUMN max_cameras integer NOT NULL DEFAULT 10 CHECK (max_cameras BETWEEN 0 AND 25),
    ADD COLUMN camera_max_height integer CHECK (camera_max_height BETWEEN 180 AND 2160);

-- A moderator can stop someone's camera in a call. Like "muted", it lasts until someone ends it.
ALTER TABLE call_limits DROP CONSTRAINT call_limits_kind_check,
    ADD CONSTRAINT call_limits_kind_check CHECK (kind IN ('muted', 'removed', 'camera_stopped'));
