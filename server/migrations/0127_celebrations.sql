-- Days of the year that people pick for themselves, and the message about them. See
-- "Celebrations" in docs/server-api.md.

ALTER TABLE servers
    -- Where they are celebrated. Empty means nowhere.
    ADD COLUMN celebrations_channel_id uuid,
    -- The last day that was dealt with, so that no restart repeats it.
    ADD COLUMN celebrated_on date,
    ADD FOREIGN KEY (id, celebrations_channel_id) REFERENCES channels (server_id, id)
        ON DELETE SET NULL (celebrations_channel_id);

-- Whether to celebrate how many years they have been a member.
ALTER TABLE members ADD COLUMN celebrates_years boolean NOT NULL DEFAULT false;

-- Never holds a year. docs/childrens-privacy.md says why.
CREATE TABLE celebration_days (
    id uuid PRIMARY KEY,
    server_id uuid NOT NULL,
    user_id uuid NOT NULL,
    month smallint NOT NULL CHECK (month BETWEEN 1 AND 12),
    day smallint NOT NULL CHECK (day BETWEEN 1 AND 31),
    words text NOT NULL,
    UNIQUE (server_id, user_id, month, day, words),
    FOREIGN KEY (server_id, user_id) REFERENCES members ON DELETE CASCADE
);

-- What the server itself wrote. The body says nothing about anyone, because names change and
-- people can take themselves out: the rest is put together when someone reads it.
ALTER TABLE messages
    DROP CONSTRAINT messages_kind_check,
    ADD CONSTRAINT messages_kind_check CHECK (kind IN
        ('message', 'ai_answer', 'ai_allowed', 'ai_turned_off', 'ai_host_off', 'ai_host_on',
         'game_news', 'celebration'));
CREATE TABLE celebrations (
    message_id uuid PRIMARY KEY REFERENCES messages ON DELETE CASCADE,
    month smallint NOT NULL,
    day smallint NOT NULL
);
CREATE TABLE celebrated_people (
    message_id uuid NOT NULL REFERENCES celebrations ON DELETE CASCADE,
    place integer NOT NULL,
    server_id uuid NOT NULL,
    user_id uuid NOT NULL,
    -- Either one of their days, or how many years they have been a member.
    day_id uuid REFERENCES celebration_days ON DELETE CASCADE,
    years integer CHECK (years > 0),
    PRIMARY KEY (message_id, place),
    CHECK ((day_id IS NULL) <> (years IS NULL)),
    FOREIGN KEY (server_id, user_id) REFERENCES members ON DELETE CASCADE
);
CREATE INDEX ON celebrated_people (server_id, user_id);
CREATE INDEX ON celebrated_people (day_id);
