-- Version 1. Next to these are the tables of OpenMLS, with the states of the groups.

-- Whose file this is. `approved` is whether another approved device, or being the first
-- one, made this device one of the person's own.
CREATE TABLE owner (
    user BLOB NOT NULL,
    session BLOB NOT NULL,
    key BLOB NOT NULL,
    approved INTEGER NOT NULL DEFAULT 0
) STRICT;

-- Key packages that others may still use. `sent` is whether the server has them.
CREATE TABLE package (
    ref BLOB PRIMARY KEY,
    data BLOB NOT NULL,
    last_resort INTEGER NOT NULL,
    made_at INTEGER NOT NULL,
    sent INTEGER NOT NULL DEFAULT 0
) STRICT;

CREATE TABLE conversation (
    id BLOB PRIMARY KEY,
    kind TEXT NOT NULL,
    group_id BLOB NOT NULL,
    -- The last entry of the line that is in this file.
    number INTEGER NOT NULL,
    -- When the server got that entry, or the last one of a copy.
    seen_at INTEGER,
    -- How far a copy from another device goes, if this one was not in the group then.
    copied_to INTEGER NOT NULL DEFAULT 0,
    -- What the person has read, and what they emptied on this device.
    read INTEGER NOT NULL DEFAULT 0,
    emptied INTEGER NOT NULL DEFAULT 0,
    state TEXT NOT NULL CHECK (state IN ('open', 'put_back', 'not_private', 'out')),
    -- The entry that could not be used.
    stopped_at INTEGER,
    -- Whether it saw this line from the first entry, so that a first count over 1 is a gap.
    from_the_start INTEGER NOT NULL DEFAULT 0,
    -- How many messages this device made here.
    count INTEGER NOT NULL DEFAULT 0,
    -- When this device last made new keys, since it joined.
    keys_at INTEGER,
    -- It joined with the last resort, so new keys can't wait for the next message.
    owes_keys INTEGER NOT NULL DEFAULT 0,
    -- It has not told the others yet which of its person's devices it knows.
    owes_devices INTEGER NOT NULL DEFAULT 0
) STRICT;

-- Every device that was ever in a conversation. `here` is whether it is in the last group.
CREATE TABLE device (
    conversation BLOB NOT NULL REFERENCES conversation (id) ON DELETE CASCADE,
    user BLOB NOT NULL,
    key BLOB NOT NULL,
    session BLOB NOT NULL,
    state TEXT NOT NULL CHECK (state IN ('start', 'unvouched', 'allowed')),
    here INTEGER NOT NULL,
    PRIMARY KEY (conversation, user, key)
) STRICT;

-- People who had left a conversation or were taken out, and were in it again when this device
-- came into a new group. The person decides whether they may stay.
CREATE TABLE returned (
    conversation BLOB NOT NULL REFERENCES conversation (id) ON DELETE CASCADE,
    user BLOB NOT NULL,
    PRIMARY KEY (conversation, user)
) STRICT;

-- What the person confirmed by comparing codes. For their own devices this is approval.
CREATE TABLE verified (user BLOB NOT NULL, key BLOB NOT NULL, PRIMARY KEY (user, key)) STRICT;
-- What a device of the same person vouched for. It is `strong` if that one was verified or
-- strongly confirmed itself.
CREATE TABLE confirmed (
    user BLOB NOT NULL,
    key BLOB NOT NULL,
    strong INTEGER NOT NULL,
    PRIMARY KEY (user, key)
) STRICT;
-- Who vouched for what, also by devices that do not count yet.
CREATE TABLE claim (
    user BLOB NOT NULL,
    by_key BLOB NOT NULL,
    key BLOB NOT NULL,
    PRIMARY KEY (user, by_key, key)
) STRICT;
CREATE TABLE revoked (user BLOB NOT NULL, key BLOB NOT NULL, PRIMARY KEY (user, key)) STRICT;

-- The count of the last message of each device, and where in the line that was.
CREATE TABLE counted (
    conversation BLOB NOT NULL REFERENCES conversation (id) ON DELETE CASCADE,
    user BLOB NOT NULL,
    key BLOB NOT NULL,
    count INTEGER NOT NULL,
    number INTEGER NOT NULL,
    PRIMARY KEY (conversation, user, key)
) STRICT;

-- The history. An erased message has only its number and time. A deleted one has lost its
-- content.
CREATE TABLE message (
    seq INTEGER PRIMARY KEY,
    conversation BLOB NOT NULL REFERENCES conversation (id) ON DELETE CASCADE,
    number INTEGER NOT NULL,
    sent_at INTEGER NOT NULL,
    user BLOB,
    session BLOB,
    key BLOB,
    id BLOB,
    -- 'text', 'edit', 'delete', 'react', 'name', 'history', 'history_files' and 'backup' are
    -- in the interface. 'history' and 'history_files' keep their content only on the device
    -- that they are for. 'broken' and 'newer' can't be read, 'erased' was taken away by the server, and 'other' shows nowhere.
    kind TEXT NOT NULL,
    -- The id of the message that this one corrects, deletes or reacts to. That one may still
    -- come.
    about BLOB,
    -- It would change something that is there, and nobody vouched for the device it is from.
    -- It counts only once somebody does.
    doubtful INTEGER NOT NULL DEFAULT 0,
    -- What was in the MLS message, byte for byte.
    content BLOB,
    UNIQUE (conversation, number)
) STRICT;
CREATE UNIQUE INDEX message_id ON message (conversation, id);
CREATE INDEX message_kind ON message (conversation, kind, number);
CREATE INDEX message_about ON message (conversation, about, number) WHERE about IS NOT NULL;
CREATE INDEX message_doubtful ON message (conversation, user, key) WHERE doubtful = 1;

-- The text of each message as it is now, with its words, for search. The row is that of the
-- message.
CREATE VIRTUAL TABLE word USING fts5 (body, tokenize = 'unicode61 remove_diacritics 0');
-- Otherwise words that were deleted would stay in the file for a while.
INSERT INTO word (word, rank) VALUES ('secure-delete', 1);

-- What happened between the messages. It stands before a message with the same number.
CREATE TABLE news (
    seq INTEGER PRIMARY KEY,
    conversation BLOB NOT NULL REFERENCES conversation (id) ON DELETE CASCADE,
    number INTEGER NOT NULL,
    at INTEGER NOT NULL,
    kind TEXT NOT NULL,
    by_user BLOB,
    -- User ids, as JSON.
    about TEXT NOT NULL DEFAULT '[]',
    until INTEGER,
    -- The first entry that this device doesn't have. `number` is the one behind the last.
    first INTEGER
) STRICT;
CREATE INDEX news_number ON news (conversation, number);

-- What the app keeps here because it is private too, such as the last names of people.
CREATE TABLE note (name TEXT PRIMARY KEY, text TEXT NOT NULL) STRICT;

-- What waits for the server, in order.
CREATE TABLE outbox (
    seq INTEGER PRIMARY KEY AUTOINCREMENT,
    conversation BLOB NOT NULL REFERENCES conversation (id) ON DELETE CASCADE,
    nonce BLOB NOT NULL UNIQUE,
    what TEXT NOT NULL CHECK (what IN ('message', 'commit', 'leave')),
    -- A message before it has a count, or what a commit is to change.
    plan TEXT NOT NULL,
    -- Whether it is about devices, so that it also goes while sending is held back.
    about_devices INTEGER NOT NULL DEFAULT 0,
    quiet INTEGER NOT NULL DEFAULT 1,
    file_ids TEXT NOT NULL DEFAULT '[]',
    id BLOB,
    sent_at INTEGER NOT NULL DEFAULT 0,
    count INTEGER,
    -- What was encrypted, as in the history.
    content TEXT,
    -- The sealed form for one epoch, or NULL if it has to be made first.
    data BLOB,
    epoch INTEGER,
    welcome BLOB,
    taken_out TEXT NOT NULL DEFAULT '[]',
    -- The server refused it for good, so it does not go again by itself.
    refused INTEGER NOT NULL DEFAULT 0
) STRICT;

-- New groups that the server has not answered for yet.
CREATE TABLE starting (
    nonce BLOB PRIMARY KEY,
    group_id BLOB NOT NULL,
    kind TEXT NOT NULL,
    info BLOB NOT NULL,
    commit_message BLOB,
    welcome BLOB
) STRICT;
