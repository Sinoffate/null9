-- The project owner chose separate text and voice channels over one that does both.
ALTER TABLE channels ADD COLUMN kind text NOT NULL DEFAULT 'text' CHECK (kind IN ('text', 'voice'));
UPDATE channels SET kind = 'voice' WHERE NOT has_text;
ALTER TABLE channels
    ALTER COLUMN kind DROP DEFAULT,
    DROP COLUMN has_text,
    DROP COLUMN has_voice;
