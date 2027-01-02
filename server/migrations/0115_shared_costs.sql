-- Costs that some people of a channel share. Only they may know that a list exists, so nothing
-- here ever makes an event of the server, whose numbers would show a gap.
CREATE TABLE cost_lists (
    id uuid PRIMARY KEY,
    server_id uuid NOT NULL,
    channel_id uuid NOT NULL,
    -- Empty once the account of whoever wrote it is deleted.
    name text NOT NULL,
    name_by uuid REFERENCES users ON DELETE SET NULL,
    -- Three letters, such as EUR. Every amount is in its smallest unit.
    currency text NOT NULL CHECK (currency ~ '^[A-Z]{3}$'),
    UNIQUE (id, server_id),
    FOREIGN KEY (server_id, channel_id) REFERENCES channels (server_id, id) ON DELETE CASCADE
);
CREATE INDEX ON cost_lists (server_id, channel_id);
CREATE INDEX ON cost_lists (name_by);

-- Who is on a list, and who was asked. Whoever goes leaves no row behind, and everything below
-- that names them goes too. So `costs::forget` has to come first: it adds what was open with
-- them to what the others carry.
CREATE TABLE cost_people (
    list_id uuid NOT NULL,
    server_id uuid NOT NULL,
    user_id uuid NOT NULL,
    -- Who asked, and when, until they say yes.
    asked_by uuid,
    asked_at timestamptz,
    -- Their own yes.
    joined_at timestamptz,
    -- What they get from people who left, in one sum. Below 0 if they owe it.
    carried bigint NOT NULL DEFAULT 0,
    PRIMARY KEY (list_id, user_id),
    CHECK ((joined_at IS NULL) = (asked_by IS NOT NULL)),
    CHECK ((asked_by IS NULL) = (asked_at IS NULL)),
    FOREIGN KEY (list_id, server_id) REFERENCES cost_lists (id, server_id) ON DELETE CASCADE,
    -- An ask goes with whoever asked.
    FOREIGN KEY (list_id, asked_by) REFERENCES cost_people ON DELETE CASCADE,
    -- Without a cascade, so that nobody leaves a server past `costs::forget`. At the end,
    -- because deleting a server deletes both in any order.
    FOREIGN KEY (server_id, user_id) REFERENCES members DEFERRABLE INITIALLY DEFERRED
);
CREATE INDEX ON cost_people (server_id, user_id);
CREATE INDEX ON cost_people (list_id, asked_by);

CREATE TABLE cost_entries (
    id uuid PRIMARY KEY,
    list_id uuid NOT NULL REFERENCES cost_lists ON DELETE CASCADE,
    -- Goes up with every change, so that nobody overwrites one that they have not seen.
    version integer NOT NULL DEFAULT 1,
    -- Empty once the account of whoever wrote it is deleted.
    what text NOT NULL,
    written_by uuid REFERENCES users ON DELETE SET NULL,
    amount bigint NOT NULL CHECK (amount > 0),
    paid_by uuid NOT NULL,
    day date NOT NULL,
    -- When the next one like it is added, and on which day of every month. Only the newest of
    -- a row has it.
    repeats_on date,
    repeat_day smallint,
    was_changed boolean NOT NULL DEFAULT false,
    -- Chosen by the app, so that sending it again after a lost answer is harmless.
    nonce uuid,
    UNIQUE (id, list_id),
    UNIQUE (list_id, nonce),
    CHECK ((repeats_on IS NULL) = (repeat_day IS NULL)),
    FOREIGN KEY (list_id, paid_by) REFERENCES cost_people ON DELETE CASCADE
);
CREATE INDEX ON cost_entries (list_id, day, id);
CREATE INDEX ON cost_entries (list_id, paid_by);
CREATE INDEX ON cost_entries (written_by);
CREATE INDEX ON cost_entries (repeats_on) WHERE repeats_on IS NOT NULL;

-- The parts of an entry. They always add up to its amount.
CREATE TABLE cost_shares (
    entry_id uuid NOT NULL,
    list_id uuid NOT NULL,
    user_id uuid NOT NULL,
    -- 0 for some if there are fewer cents than people.
    amount bigint NOT NULL CHECK (amount >= 0),
    PRIMARY KEY (entry_id, user_id),
    FOREIGN KEY (entry_id, list_id) REFERENCES cost_entries (id, list_id) ON DELETE CASCADE,
    FOREIGN KEY (list_id, user_id) REFERENCES cost_people ON DELETE CASCADE
);
CREATE INDEX ON cost_shares (list_id, user_id);

-- Who says that an entry is not right. It doesn't count while there is one.
CREATE TABLE cost_objections (
    entry_id uuid NOT NULL,
    list_id uuid NOT NULL,
    user_id uuid NOT NULL,
    words text NOT NULL,
    PRIMARY KEY (entry_id, user_id),
    FOREIGN KEY (entry_id, list_id) REFERENCES cost_entries (id, list_id) ON DELETE CASCADE,
    FOREIGN KEY (list_id, user_id) REFERENCES cost_people ON DELETE CASCADE
);
CREATE INDEX ON cost_objections (list_id, user_id);

-- Money that someone gave back. It counts once whoever got it says so.
CREATE TABLE cost_payments (
    id uuid PRIMARY KEY,
    list_id uuid NOT NULL REFERENCES cost_lists ON DELETE CASCADE,
    from_id uuid NOT NULL,
    to_id uuid NOT NULL,
    amount bigint NOT NULL CHECK (amount > 0),
    day date NOT NULL,
    is_received boolean NOT NULL,
    nonce uuid,
    UNIQUE (list_id, nonce),
    CHECK (from_id <> to_id),
    FOREIGN KEY (list_id, from_id) REFERENCES cost_people ON DELETE CASCADE,
    FOREIGN KEY (list_id, to_id) REFERENCES cost_people ON DELETE CASCADE
);
CREATE INDEX ON cost_payments (list_id, from_id);
CREATE INDEX ON cost_payments (list_id, to_id);
