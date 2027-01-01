-- Whether people inside a voice channel can let in someone whose roles don't, for one visit.
ALTER TABLE channels ADD COLUMN allows_visitors boolean NOT NULL DEFAULT false
    CHECK (NOT allows_visitors OR kind = 'voice');
