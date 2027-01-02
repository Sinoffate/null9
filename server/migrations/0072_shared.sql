-- For the list of everything that was shared in a channel, the newest first. The ids of messages
-- are in the order of their time. The first index also does the work of the one it replaces.
CREATE INDEX files_shared ON files (channel_id, message_id);
DROP INDEX files_channel_id_idx;

-- The condition is the same as in src/shared.rs, or PostgreSQL would not use this.
CREATE INDEX messages_links ON messages (channel_id, id) WHERE body ~* 'https?://';
