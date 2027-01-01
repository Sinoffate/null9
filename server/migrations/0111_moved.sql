-- The whole server moved to this machine with a file, or back. See docs/move-server.md.
ALTER TABLE takeovers ADD COLUMN moved boolean NOT NULL DEFAULT false;
