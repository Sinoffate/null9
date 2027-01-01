-- Dice that the server rolled for a message. The body then holds the same as text, for older
-- apps. Emptied with it.
ALTER TABLE messages ADD COLUMN roll jsonb;
