-- Someone can mute one channel, or everything in a server. Their levels stay for afterwards.
ALTER TABLE members ADD COLUMN notify_muted boolean NOT NULL DEFAULT false;
ALTER TABLE channel_notify ADD COLUMN muted boolean NOT NULL DEFAULT false;
-- A muted channel can still follow its server.
ALTER TABLE channel_notify ALTER COLUMN level DROP NOT NULL;
