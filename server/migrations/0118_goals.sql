-- A message with something that the channel wants to finish together by a day. Its body is what.
CREATE TABLE goals (
    message_id uuid PRIMARY KEY REFERENCES messages ON DELETE CASCADE,
    -- Empty for a goal that each person reaches alone.
    target integer CHECK (target BETWEEN 1 AND 999999),
    -- How far everyone together is. It stays when someone who added to it leaves.
    number integer CHECK (number BETWEEN 0 AND 999999),
    -- Moves to an earlier time when someone ends it.
    ends_at timestamptz NOT NULL,
    -- Grows with each change of the words, the target or the last day.
    version integer NOT NULL DEFAULT 1,
    -- The number, or how many people were done. Set together with the message that says so, and
    -- empty until then. It stays when what people said is deleted.
    reached integer,
    -- The same goal, set again.
    next_id uuid UNIQUE REFERENCES goals ON DELETE SET NULL,
    -- The last change, with what was there before if that is different now. The name goes with
    -- what people said.
    changed_by uuid REFERENCES users ON DELETE SET NULL,
    changed_at timestamptz,
    old_target integer,
    old_ends_at timestamptz,
    CHECK ((target IS NULL) = (number IS NULL))
);
CREATE INDEX ON goals (ends_at);
CREATE INDEX ON goals (changed_by);

-- One row for each person who said how far they are, or added to the number. Leaving the server
-- takes it away.
CREATE TABLE goal_people (
    message_id uuid NOT NULL REFERENCES goals ON DELETE CASCADE,
    server_id uuid NOT NULL,
    user_id uuid NOT NULL,
    -- On the way, if not. Empty for a goal with a target.
    is_done boolean,
    -- How much of the number is theirs. Only they get to see it.
    part integer CHECK (part > 0),
    -- The first time, so that nobody moves in the list.
    said_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (message_id, user_id),
    CHECK ((is_done IS NULL) <> (part IS NULL)),
    FOREIGN KEY (server_id, user_id) REFERENCES members ON DELETE CASCADE
);
CREATE INDEX ON goal_people (server_id, user_id);

-- What the server wrote when a goal was over, like `roll`.
ALTER TABLE messages ADD COLUMN goal_result jsonb;

-- What it takes to show a hidden message again.
ALTER TABLE hidden_messages ADD COLUMN goal jsonb, ADD COLUMN goal_result jsonb;
