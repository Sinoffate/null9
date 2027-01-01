-- News of games from Steam, posted in channels. See "News of games" in docs/server-api.md.

-- Which games someone chose for a channel.
CREATE TABLE game_news (
    id uuid PRIMARY KEY,
    server_id uuid NOT NULL REFERENCES servers ON DELETE CASCADE,
    channel_id uuid NOT NULL REFERENCES channels ON DELETE CASCADE,
    -- Its number at Steam.
    app_id integer NOT NULL CHECK (app_id > 0),
    name text NOT NULL,
    -- Or everything that its maker announces.
    only_updates boolean NOT NULL,
    -- Only what came out after this is posted.
    since timestamptz NOT NULL DEFAULT now(),
    UNIQUE (channel_id, app_id)
);
CREATE INDEX ON game_news (server_id);
CREATE INDEX ON game_news (app_id);

-- When Steam was last asked about a game. Kept here, so that a restart or choosing the game
-- again never asks more often than allowed.
CREATE TABLE steam_asked (
    app_id integer PRIMARY KEY,
    asked_at timestamptz NOT NULL,
    -- Whether the last answer could be used. Empty before the first one.
    works boolean
);

-- What was dealt with already, so that nothing is posted twice.
CREATE TABLE game_news_seen (
    news_id uuid NOT NULL REFERENCES game_news ON DELETE CASCADE,
    -- Steam's own number for it.
    gid text NOT NULL,
    published_at timestamptz NOT NULL,
    PRIMARY KEY (news_id, gid)
);

-- The body of such a message says nothing that comes from Steam, so that whatever shows a
-- message without knowing its kind never shows a stranger's text as if a person had written it.
ALTER TABLE messages
    DROP CONSTRAINT messages_kind_check,
    ADD CONSTRAINT messages_kind_check CHECK (kind IN
        ('message', 'ai_answer', 'ai_allowed', 'ai_turned_off', 'ai_host_off', 'ai_host_on',
         'game_news'));
CREATE TABLE game_posts (
    message_id uuid PRIMARY KEY REFERENCES messages ON DELETE CASCADE,
    app_id integer NOT NULL,
    name text NOT NULL,
    title text NOT NULL,
    link text NOT NULL
);
