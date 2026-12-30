-- What people say about themselves for now, such as "On holiday". Nobody who is simply
-- online has a row.
CREATE TABLE statuses (
    user_id uuid PRIMARY KEY REFERENCES users ON DELETE CASCADE,
    availability text NOT NULL CHECK (availability IN ('online', 'away', 'do_not_disturb')),
    emoji text NOT NULL,
    words text NOT NULL,
    -- When the emoji and the words end. The availability stays until the person changes it.
    ends_at timestamptz,
    CHECK (availability <> 'online' OR emoji <> '' OR words <> ''),
    CHECK (ends_at IS NULL OR emoji <> '' OR words <> '')
);
CREATE INDEX ON statuses (ends_at) WHERE ends_at IS NOT NULL;

-- As others see them, without what has ended but is not removed yet.
CREATE VIEW shown_statuses AS
SELECT user_id, jsonb_build_object(
    'availability', availability,
    'emoji', CASE WHEN has_ended THEN '' ELSE emoji END,
    'words', CASE WHEN has_ended THEN '' ELSE words END,
    'ends_at', CASE WHEN has_ended THEN NULL ELSE ends_at END) AS status
FROM (SELECT *, coalesce(ends_at <= now(), false) AS has_ended FROM statuses) s
WHERE availability <> 'online' OR NOT has_ended;
