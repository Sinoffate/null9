-- How many devices outside a voice channel's call may watch one share in it. Each of them
-- takes as much of the media server's upload as someone in the call.
ALTER TABLE servers
    ADD COLUMN max_viewers integer NOT NULL DEFAULT 25 CHECK (max_viewers BETWEEN 0 AND 99);
