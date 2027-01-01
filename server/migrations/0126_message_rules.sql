-- Rules that a server checks messages with by itself. What each one looks for is in
-- src/message_rules.rs.
CREATE TABLE message_rules (
    server_id uuid NOT NULL REFERENCES servers ON DELETE CASCADE,
    kind text NOT NULL CHECK (kind IN ('words', 'links', 'mentions', 'repeats')),
    mode text NOT NULL CHECK (mode IN ('off', 'trial', 'on')),
    -- What it does with a message that it finds: hold it back, tell the moderators, and time
    -- the person out for so long.
    holds boolean NOT NULL,
    tells boolean NOT NULL,
    timeout_minutes integer CHECK (timeout_minutes BETWEEN 1 AND 1440),
    -- As they were typed. Only for `words`.
    words text[] NOT NULL DEFAULT '{}',
    -- Only for those kinds that need them.
    most integer,
    minutes integer,
    days integer,
    -- Goes up with each change, so that nobody overwrites what they have not seen.
    version integer NOT NULL,
    trial_since timestamptz,
    -- The rank of whoever saved it last. It times out only people below that.
    by_owner boolean NOT NULL,
    rank_role_id uuid,
    PRIMARY KEY (server_id, kind),
    CHECK (holds OR tells OR timeout_minutes IS NOT NULL),
    CHECK ((mode = 'trial') = (trial_since IS NOT NULL)),
    FOREIGN KEY (server_id, rank_role_id) REFERENCES roles (server_id, id)
        ON DELETE SET NULL (rank_role_id)
);
CREATE INDEX ON message_rules (rank_role_id);

-- Where a rule does not count, and for whom.
CREATE TABLE message_rule_exceptions (
    server_id uuid NOT NULL,
    kind text NOT NULL,
    channel_id uuid,
    group_id uuid,
    role_id uuid,
    CHECK (num_nonnulls(channel_id, group_id, role_id) = 1),
    UNIQUE NULLS NOT DISTINCT (server_id, kind, channel_id, group_id, role_id),
    FOREIGN KEY (server_id, kind) REFERENCES message_rules ON DELETE CASCADE,
    FOREIGN KEY (server_id, channel_id) REFERENCES channels (server_id, id) ON DELETE CASCADE,
    FOREIGN KEY (server_id, group_id) REFERENCES channel_groups (server_id, id) ON DELETE CASCADE,
    FOREIGN KEY (server_id, role_id) REFERENCES roles (server_id, id) ON DELETE CASCADE
);
CREATE INDEX ON message_rule_exceptions (channel_id);
CREATE INDEX ON message_rule_exceptions (group_id);
CREATE INDEX ON message_rule_exceptions (role_id);

-- What a rule that is being tried out would have found. Only which message, never its text.
CREATE TABLE message_rule_catches (
    server_id uuid NOT NULL,
    kind text NOT NULL,
    message_id uuid NOT NULL REFERENCES messages ON DELETE CASCADE,
    caught_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    PRIMARY KEY (message_id, kind),
    FOREIGN KEY (server_id, kind) REFERENCES message_rules ON DELETE CASCADE
);
CREATE INDEX ON message_rule_catches (server_id, kind);
CREATE INDEX ON message_rule_catches (caught_at);

-- A rule can put an entry among the reports. Nobody sent such a one. `times` counts what it
-- found, and `body`, `message_id` and `sent_at` are of the newest.
ALTER TABLE reports
    ADD COLUMN rule text,
    ADD COLUMN times integer NOT NULL DEFAULT 1;

-- The newest messages of an entry by a rule.
CREATE TABLE report_messages (
    report_id uuid NOT NULL REFERENCES reports ON DELETE CASCADE,
    -- Empty for one that was held back, because it was never stored as a message.
    message_id uuid REFERENCES messages ON DELETE SET NULL,
    body text NOT NULL,
    -- The names of its files.
    files text[] NOT NULL,
    was_held boolean NOT NULL,
    sent_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
CREATE INDEX ON report_messages (report_id);
CREATE INDEX ON report_messages (message_id);

-- The rule that gave a timeout. `given_by` is empty then.
ALTER TABLE timeouts ADD COLUMN rule text;

-- Setting these rules is a new permission, number 61. No existing role gets it.
