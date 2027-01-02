-- A line that tells a channel that its author saved a copy of it, and no message of theirs.
ALTER TABLE messages ADD COLUMN saved_copy boolean NOT NULL DEFAULT false;
