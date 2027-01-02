-- A message that gives away game keys. Its body is the name of the game. The keys themselves
-- never come here: they stay with whoever gives them away, until that person's app sends each to
-- a winner as a private message.
CREATE TABLE giveaways (
    message_id uuid PRIMARY KEY REFERENCES messages ON DELETE CASCADE,
    keys smallint NOT NULL,
    -- For a gift without a key. The two talk to each other.
    by_hand boolean NOT NULL,
    ends_at timestamptz NOT NULL,
    -- 'open' until winners are drawn, and again if some keys are left and given away once more.
    state text NOT NULL DEFAULT 'open' CHECK (state IN ('open', 'drawn', 'called_off', 'ended'))
);
CREATE INDEX ON giveaways (ends_at) WHERE state = 'open';

-- One row for each person who would like a key. Leaving the server takes it away. The rows stay
-- as long as the message, because someone else may be drawn later.
CREATE TABLE giveaway_entries (
    message_id uuid NOT NULL REFERENCES giveaways ON DELETE CASCADE,
    server_id uuid NOT NULL,
    user_id uuid NOT NULL,
    PRIMARY KEY (message_id, user_id),
    FOREIGN KEY (server_id, user_id) REFERENCES members ON DELETE CASCADE
);
CREATE INDEX ON giveaway_entries (server_id, user_id);

CREATE TABLE giveaway_winners (
    message_id uuid NOT NULL REFERENCES giveaways ON DELETE CASCADE,
    user_id uuid NOT NULL REFERENCES users ON DELETE CASCADE,
    won_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    -- Someone else was drawn in their place. They can't win it again.
    passed boolean NOT NULL DEFAULT false,
    -- Whether their app told them, and whether it has the key.
    seen boolean NOT NULL DEFAULT false,
    got boolean NOT NULL DEFAULT false,
    PRIMARY KEY (message_id, user_id)
);
CREATE INDEX ON giveaway_winners (user_id);

-- What it takes to show one again that was hidden because of a report.
ALTER TABLE hidden_messages ADD COLUMN giveaway jsonb;
