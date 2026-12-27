-- The voice channel that idle people's apps move to, and after how long. Both empty means
-- off. Only the minutes are left when the channel was deleted, which turns it off too.
ALTER TABLE servers
    ADD COLUMN away_channel_id uuid,
    ADD COLUMN away_minutes integer CHECK (away_minutes > 0),
    ADD CHECK (away_channel_id IS NULL OR away_minutes IS NOT NULL),
    ADD FOREIGN KEY (id, away_channel_id) REFERENCES channels (server_id, id)
        ON DELETE SET NULL (away_channel_id);
