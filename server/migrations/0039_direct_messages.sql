-- Private messages between people, which this server passes on and can't read. The design is
-- in docs/direct-messages.md. Tables whose name starts with "direct_" are left out of backups:
-- an old copy of a group could let someone back in who has left it since.

ALTER TABLE users ADD COLUMN who_may_write text NOT NULL DEFAULT 'ask'
    CHECK (who_may_write IN ('ask', 'everyone', 'nobody'));

CREATE TABLE conversations (
    id uuid PRIMARY KEY,
    -- 'own' is for the devices of one person.
    kind text NOT NULL CHECK (kind IN ('own', 'pair', 'group')),
    -- The two people of a pair, the lower id first. Empty once one of them has left.
    pair_low uuid REFERENCES users ON DELETE CASCADE,
    pair_high uuid REFERENCES users ON DELETE CASCADE,
    -- Of the newest entry in the line. Each number is used once, also by later groups.
    last_number bigint NOT NULL DEFAULT 0,
    -- Of the newest entry that counts as unread.
    last_message bigint NOT NULL DEFAULT 0,
    UNIQUE (pair_low, pair_high)
);
CREATE INDEX ON conversations (pair_high);

CREATE TABLE conversation_people (
    conversation_id uuid NOT NULL REFERENCES conversations ON DELETE CASCADE,
    user_id uuid NOT NULL REFERENCES users ON DELETE CASCADE,
    -- Orders people by when they came. The first one runs a group.
    place bigint GENERATED ALWAYS AS IDENTITY,
    accepted boolean NOT NULL,
    -- They deleted the request. Nobody else is told.
    declined boolean NOT NULL DEFAULT false,
    -- Who asked them, until they accept.
    asked_by uuid REFERENCES users ON DELETE SET NULL,
    -- Messages from this person that the other one of a pair has not accepted yet.
    sent_unasked integer NOT NULL DEFAULT 0,
    read bigint NOT NULL DEFAULT 0,
    level text NOT NULL DEFAULT 'all' CHECK (level IN ('all', 'nothing')),
    PRIMARY KEY (conversation_id, user_id)
);
CREATE INDEX ON conversation_people (user_id);
CREATE INDEX ON conversation_people (asked_by) WHERE NOT accepted;

-- Devices that can take part. One that is not in here gets nothing of all this.
CREATE TABLE direct_devices (
    session_id uuid PRIMARY KEY REFERENCES sessions ON DELETE CASCADE,
    user_id uuid NOT NULL REFERENCES users ON DELETE CASCADE,
    state text NOT NULL DEFAULT 'new' CHECK (state IN ('new', 'waiting', 'approved')),
    -- Public. The same in all key packages of the device.
    device_key bytea NOT NULL
);
CREATE INDEX ON direct_devices (user_id);

-- What others need to add a device while it is offline.
CREATE TABLE direct_key_packages (
    -- The name that MLS has for it.
    reference bytea PRIMARY KEY,
    session_id uuid NOT NULL REFERENCES direct_devices ON DELETE CASCADE,
    package bytea NOT NULL,
    -- Can be used more than once, and only when no other is left.
    is_last_resort boolean NOT NULL,
    expires_at timestamptz NOT NULL
);
CREATE UNIQUE INDEX ON direct_key_packages (session_id) WHERE is_last_resort;
CREATE INDEX ON direct_key_packages (session_id, expires_at);

-- Which key packages a device was given, and for what. Good for ten minutes.
CREATE TABLE direct_handouts (
    id uuid PRIMARY KEY,
    session_id uuid NOT NULL REFERENCES direct_devices ON DELETE CASCADE,
    -- Empty for a conversation that is still to be made.
    conversation_id uuid REFERENCES conversations ON DELETE CASCADE,
    -- Their names in MLS.
    packages bytea[] NOT NULL,
    made_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX ON direct_handouts (session_id, made_at);
CREATE INDEX ON direct_handouts (conversation_id);

-- The public side of the MLS group of a conversation. Without a row, it needs a new group.
CREATE TABLE direct_groups (
    conversation_id uuid PRIMARY KEY REFERENCES conversations ON DELETE CASCADE,
    group_id uuid NOT NULL UNIQUE,
    epoch bigint NOT NULL,
    -- A proposal waits for someone to use it.
    has_proposals boolean NOT NULL DEFAULT false,
    state bytea NOT NULL
);

-- The devices in that group. They stay here after their sign-in has ended, until a commit
-- has removed them.
CREATE TABLE direct_members (
    conversation_id uuid NOT NULL REFERENCES conversations ON DELETE CASCADE,
    session_id uuid NOT NULL,
    user_id uuid NOT NULL,
    -- The entry that added the device. It gets those after it.
    joined_at bigint NOT NULL,
    -- It has stored everything up to here.
    have bigint NOT NULL,
    last_key_change timestamptz,
    -- Its removal is proposed.
    is_going boolean NOT NULL DEFAULT false,
    added_at timestamptz NOT NULL DEFAULT now(),
    -- What the device needs to get in, until it has that.
    welcome bytea,
    welcome_epoch bigint,
    welcome_tag bytea,
    PRIMARY KEY (conversation_id, session_id)
);
CREATE INDEX ON direct_members (session_id);
CREATE INDEX ON direct_members (user_id);

-- Devices that could not go on, and the entry where that happened.
CREATE TABLE direct_put_back (
    conversation_id uuid NOT NULL REFERENCES conversations ON DELETE CASCADE,
    session_id uuid NOT NULL REFERENCES direct_devices ON DELETE CASCADE,
    number bigint NOT NULL,
    PRIMARY KEY (conversation_id, session_id)
);
CREATE INDEX ON direct_put_back (session_id);

-- The line of each conversation, until every device in it has everything.
CREATE TABLE direct_entries (
    conversation_id uuid NOT NULL REFERENCES conversations ON DELETE CASCADE,
    number bigint NOT NULL,
    kind text NOT NULL CHECK (kind IN ('proposal', 'commit', 'message', 'erased')),
    group_id uuid NOT NULL,
    epoch bigint NOT NULL,
    -- Empty for what this server proposed, and once the author has deleted their account.
    user_id uuid,
    session_id uuid,
    nonce uuid,
    sent_at timestamptz NOT NULL DEFAULT now(),
    quiet boolean NOT NULL,
    data bytea NOT NULL,
    file_ids uuid[] NOT NULL DEFAULT '{}',
    PRIMARY KEY (conversation_id, number)
);
CREATE INDEX ON direct_entries (sent_at);
CREATE INDEX ON direct_entries (user_id);

-- So that sending something again after a lost answer is harmless.
CREATE TABLE direct_nonces (
    session_id uuid NOT NULL REFERENCES sessions ON DELETE CASCADE,
    nonce uuid NOT NULL,
    conversation_id uuid NOT NULL REFERENCES conversations ON DELETE CASCADE,
    number bigint NOT NULL,
    sent_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (session_id, nonce)
);
CREATE INDEX ON direct_nonces (conversation_id);
CREATE INDEX ON direct_nonces (sent_at);

-- A file is in a channel or in a conversation. Those in a conversation are sealed, and have no
-- name here.
ALTER TABLE files ALTER COLUMN channel_id DROP NOT NULL,
    ADD COLUMN conversation_id uuid REFERENCES conversations ON DELETE CASCADE,
    ADD COLUMN sent_direct boolean NOT NULL DEFAULT false,
    ADD CHECK (num_nonnulls(channel_id, conversation_id) = 1);
CREATE INDEX ON files (conversation_id);
