CREATE TABLE users (
    id uuid PRIMARY KEY,
    username text NOT NULL UNIQUE,
    display_name text NOT NULL,
    password_hash text NOT NULL,
    -- May create servers on this installation. Gives no access to other people's servers.
    is_admin boolean NOT NULL DEFAULT false,
    created_at timestamptz NOT NULL DEFAULT now()
);

-- One row per signed-in device.
CREATE TABLE sessions (
    id uuid PRIMARY KEY,
    user_id uuid NOT NULL REFERENCES users ON DELETE CASCADE,
    token_hash bytea NOT NULL UNIQUE,
    device_name text NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    last_used_at timestamptz NOT NULL DEFAULT now(),
    expires_at timestamptz NOT NULL
);
CREATE INDEX ON sessions (user_id);
CREATE INDEX ON sessions (expires_at);

CREATE TABLE servers (
    id uuid PRIMARY KEY,
    name text NOT NULL,
    owner_id uuid NOT NULL REFERENCES users,
    -- Number of the newest event. Raising it locks the row, so events in one
    -- server are numbered in the order they commit, with no gaps.
    last_event bigint NOT NULL DEFAULT 0,
    created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX ON servers (owner_id);

CREATE TABLE members (
    server_id uuid NOT NULL REFERENCES servers ON DELETE CASCADE,
    user_id uuid NOT NULL REFERENCES users ON DELETE CASCADE,
    joined_at timestamptz NOT NULL DEFAULT now(),
    -- Messages up to this event count as read for a new member.
    joined_seq bigint NOT NULL,
    PRIMARY KEY (server_id, user_id)
);
CREATE INDEX ON members (user_id);

CREATE TABLE bans (
    server_id uuid NOT NULL REFERENCES servers ON DELETE CASCADE,
    user_id uuid NOT NULL REFERENCES users ON DELETE CASCADE,
    banned_by uuid REFERENCES users ON DELETE SET NULL,
    reason text NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (server_id, user_id)
);

-- Position 0 is the role that every member has.
CREATE TABLE roles (
    id uuid PRIMARY KEY,
    server_id uuid NOT NULL REFERENCES servers ON DELETE CASCADE,
    name text NOT NULL,
    position integer NOT NULL CHECK (position >= 0),
    permissions bigint NOT NULL,
    UNIQUE (server_id, position) DEFERRABLE INITIALLY DEFERRED,
    UNIQUE (server_id, id)
);

CREATE TABLE member_roles (
    server_id uuid NOT NULL,
    user_id uuid NOT NULL,
    role_id uuid NOT NULL,
    PRIMARY KEY (server_id, user_id, role_id),
    FOREIGN KEY (server_id, user_id) REFERENCES members ON DELETE CASCADE,
    FOREIGN KEY (server_id, role_id) REFERENCES roles (server_id, id) ON DELETE CASCADE
);
CREATE INDEX ON member_roles (role_id);

CREATE TABLE channel_groups (
    id uuid PRIMARY KEY,
    server_id uuid NOT NULL REFERENCES servers ON DELETE CASCADE,
    name text NOT NULL,
    position integer NOT NULL,
    UNIQUE (server_id, id)
);

CREATE TABLE channels (
    id uuid PRIMARY KEY,
    server_id uuid NOT NULL REFERENCES servers ON DELETE CASCADE,
    group_id uuid,
    name text NOT NULL,
    topic text NOT NULL,
    position integer NOT NULL,
    -- What the channel can be used for. Both may be on.
    has_text boolean NOT NULL,
    has_voice boolean NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (server_id, id),
    FOREIGN KEY (server_id, group_id) REFERENCES channel_groups (server_id, id)
        ON DELETE SET NULL (group_id)
);
CREATE INDEX ON channels (server_id, group_id);

CREATE TABLE channel_overrides (
    server_id uuid NOT NULL,
    channel_id uuid NOT NULL,
    role_id uuid NOT NULL,
    allow bigint NOT NULL,
    deny bigint NOT NULL,
    PRIMARY KEY (channel_id, role_id),
    CHECK (allow & deny = 0),
    FOREIGN KEY (server_id, channel_id) REFERENCES channels (server_id, id) ON DELETE CASCADE,
    FOREIGN KEY (server_id, role_id) REFERENCES roles (server_id, id) ON DELETE CASCADE
);
CREATE INDEX ON channel_overrides (server_id, role_id);

CREATE TABLE invites (
    id uuid PRIMARY KEY,
    code text NOT NULL UNIQUE,
    server_id uuid NOT NULL REFERENCES servers ON DELETE CASCADE,
    created_by uuid REFERENCES users ON DELETE SET NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    expires_at timestamptz NOT NULL,
    max_uses integer NOT NULL CHECK (max_uses > 0),
    uses integer NOT NULL DEFAULT 0
);
CREATE INDEX ON invites (server_id);

CREATE TABLE messages (
    id uuid PRIMARY KEY,
    channel_id uuid NOT NULL REFERENCES channels ON DELETE CASCADE,
    -- The event number that created the message. Orders messages in a server.
    seq bigint NOT NULL,
    author_id uuid NOT NULL REFERENCES users,
    thread_root_id uuid REFERENCES messages ON DELETE CASCADE,
    body text NOT NULL,
    -- Chosen by the app, so that sending again after a lost reply is harmless.
    nonce uuid NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    edited_at timestamptz,
    deleted_at timestamptz,
    -- 'simple' does no stemming, so names in code and every language work alike.
    search tsvector NOT NULL GENERATED ALWAYS AS (to_tsvector('simple', body)) STORED,
    UNIQUE (author_id, nonce)
);
CREATE INDEX messages_timeline ON messages (channel_id, seq) WHERE thread_root_id IS NULL;
CREATE INDEX messages_thread ON messages (thread_root_id, seq) WHERE thread_root_id IS NOT NULL;
CREATE INDEX messages_search ON messages USING gin (search);

CREATE TABLE mentions (
    message_id uuid NOT NULL REFERENCES messages ON DELETE CASCADE,
    user_id uuid NOT NULL REFERENCES users ON DELETE CASCADE,
    channel_id uuid NOT NULL REFERENCES channels ON DELETE CASCADE,
    seq bigint NOT NULL,
    PRIMARY KEY (message_id, user_id)
);
CREATE INDEX ON mentions (user_id, channel_id, seq);
CREATE INDEX ON mentions (channel_id);

CREATE TABLE read_markers (
    user_id uuid NOT NULL REFERENCES users ON DELETE CASCADE,
    channel_id uuid NOT NULL REFERENCES channels ON DELETE CASCADE,
    seq bigint NOT NULL,
    PRIMARY KEY (user_id, channel_id)
);
CREATE INDEX ON read_markers (channel_id);

-- What changed, so that an app can catch up after losing its connection.
-- Holds ids only: message text is read when the event is delivered, so deleting
-- a message also removes its text from here.
CREATE TABLE events (
    server_id uuid NOT NULL REFERENCES servers ON DELETE CASCADE,
    seq bigint NOT NULL,
    kind text NOT NULL,
    -- When set, only people who can see the channel receive the event.
    channel_id uuid,
    subject_id uuid,
    created_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (server_id, seq)
);
CREATE INDEX ON events (created_at);
