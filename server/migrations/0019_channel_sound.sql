-- How voices are sent in a voice channel. Text channels keep the same values, unused.
ALTER TABLE channels
    ADD COLUMN sound_mode text NOT NULL DEFAULT 'voice' CHECK (sound_mode IN ('voice', 'music')),
    ADD COLUMN sound_kbps integer NOT NULL DEFAULT 96 CHECK (sound_kbps > 0);
