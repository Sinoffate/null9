-- What people ticked off on the page of what they missed. Reading a channel or thread is kept
-- elsewhere, and none of this changes it. Each row goes 30 days after the tick: the page goes
-- back no further, so by then it hides nothing any more.

-- Goes with the mention, so also with the message.
CREATE TABLE caught_up_mentions (
    message_id uuid NOT NULL,
    user_id uuid NOT NULL,
    at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (message_id, user_id),
    FOREIGN KEY (message_id, user_id) REFERENCES mentions ON DELETE CASCADE
);
CREATE INDEX ON caught_up_mentions (at);

CREATE TABLE caught_up_polls (
    message_id uuid NOT NULL REFERENCES polls ON DELETE CASCADE,
    user_id uuid NOT NULL REFERENCES users ON DELETE CASCADE,
    at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (message_id, user_id)
);
CREATE INDEX ON caught_up_polls (user_id);
CREATE INDEX ON caught_up_polls (at);

-- Replies up to this event. Someone who stops following the thread has no use for it.
CREATE TABLE caught_up_threads (
    user_id uuid NOT NULL,
    root_id uuid NOT NULL,
    seq bigint NOT NULL,
    at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (user_id, root_id),
    FOREIGN KEY (user_id, root_id) REFERENCES thread_follows ON DELETE CASCADE
);
CREATE INDEX ON caught_up_threads (root_id);
CREATE INDEX ON caught_up_threads (at);

-- Everything in a server up to this event, for "All seen".
CREATE TABLE caught_up_servers (
    server_id uuid NOT NULL,
    user_id uuid NOT NULL,
    seq bigint NOT NULL,
    at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (server_id, user_id),
    FOREIGN KEY (server_id, user_id) REFERENCES members ON DELETE CASCADE
);
CREATE INDEX ON caught_up_servers (at);

-- The ids of messages begin with the time, so this finds someone's newest mentions in every
-- server at once.
CREATE INDEX ON mentions (user_id, message_id);

-- For those that are still open.
CREATE INDEX ON polls (ends_at);
