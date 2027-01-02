-- The host's own AI, which answers questions in threads. See docs/own-ai.md.

-- Whether people may ask it in a channel. It is never given a message that is older than this.
ALTER TABLE channels
    ADD COLUMN ai_since_seq bigint,
    ADD COLUMN ai_since timestamptz,
    -- Empty once their account is deleted.
    ADD COLUMN ai_allowed_by uuid REFERENCES users ON DELETE SET NULL,
    ADD CHECK ((ai_since_seq IS NULL) = (ai_since IS NULL));
CREATE INDEX ON channels (ai_allowed_by);

-- What the server itself wrote has a kind of its own, and no author.
ALTER TABLE messages
    ADD COLUMN kind text NOT NULL DEFAULT 'message' CHECK (kind IN
        ('message', 'ai_answer', 'ai_allowed', 'ai_turned_off', 'ai_host_off', 'ai_host_on')),
    -- Who asked for an answer, or who allowed the AI or turned it off.
    ADD COLUMN by_id uuid REFERENCES users ON DELETE SET NULL,
    DROP CONSTRAINT only_deleted_messages_lack_an_author,
    ADD CONSTRAINT only_deleted_messages_lack_an_author
        CHECK (kind <> 'message' OR author_id IS NOT NULL OR deleted_at IS NOT NULL),
    ADD CHECK (kind = 'message' OR author_id IS NULL),
    ADD CHECK (kind <> 'message' OR by_id IS NULL);
CREATE INDEX ON messages (by_id) WHERE by_id IS NOT NULL;

-- Which messages asked the AI, and what became of that. The line of those that wait is only in
-- memory, so after a restart those that still say so are lost.
CREATE TABLE ai_questions (
    message_id uuid PRIMARY KEY REFERENCES messages ON DELETE CASCADE,
    state text NOT NULL CHECK (state IN
        ('waiting', 'answered', 'stopped', 'dropped', 'no_answer', 'nothing_said', 'lost'))
);
CREATE INDEX ON ai_questions (message_id) WHERE state = 'waiting';

-- The body of such a message only says that an AI answered, so that whatever shows a message
-- without knowing its kind never shows the answer as if a person had written it.
CREATE TABLE ai_answers (
    message_id uuid PRIMARY KEY REFERENCES messages ON DELETE CASCADE,
    question_id uuid NOT NULL REFERENCES messages ON DELETE CASCADE,
    text text NOT NULL,
    -- Whether it was longer than what is kept.
    cut_off boolean NOT NULL
);
CREATE INDEX ON ai_answers (question_id);

-- Which messages the AI was given for an answer.
CREATE TABLE ai_given (
    answer_id uuid NOT NULL REFERENCES ai_answers ON DELETE CASCADE,
    message_id uuid NOT NULL REFERENCES messages ON DELETE CASCADE,
    -- As it was then, to tell whether the message was edited since.
    edited_at timestamptz,
    PRIMARY KEY (answer_id, message_id)
);
CREATE INDEX ON ai_given (message_id);

-- What the settings of the machine said at the last start.
CREATE TABLE ai_machine (
    is_only_row boolean PRIMARY KEY DEFAULT true CHECK (is_only_row),
    is_on boolean NOT NULL,
    -- A hash of the address and the model, and an id that changes with them.
    setup bytea NOT NULL,
    setup_id uuid NOT NULL,
    -- What the host calls the model.
    words text NOT NULL
);

-- An answer may repeat what it was given. So whatever deletes a message deletes every answer
-- that was given it as well, and the answers that were given those. This is here and not in the
-- server's code, so that no new way to delete messages can forget it.
CREATE FUNCTION delete_ai_answers() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
    gone uuid[];
    answer record;
    number bigint;
BEGIN
    WITH RECURSIVE told AS (
        SELECT g.answer_id FROM ai_given g WHERE g.message_id = NEW.id
        UNION
        SELECT g.answer_id FROM ai_given g JOIN told ON g.message_id = told.answer_id)
    SELECT coalesce(array_agg(answer_id), '{}') INTO gone FROM told;
    FOR answer IN
        UPDATE messages m SET body = '', deleted_at = now() FROM channels c
        WHERE m.id = ANY(gone) AND m.deleted_at IS NULL AND c.id = m.channel_id
        RETURNING m.id, m.channel_id, c.server_id
    LOOP
        -- The same as `events::emit`.
        UPDATE servers SET last_event = last_event + 1 WHERE id = answer.server_id
            RETURNING last_event INTO number;
        INSERT INTO events (server_id, seq, kind, channel_id, subject_id)
            VALUES (answer.server_id, number, 'message_updated', answer.channel_id, answer.id);
        PERFORM pg_notify('null9', 'server:' || answer.server_id || ':' || number);
    END LOOP;
    gone := gone || NEW.id;
    DELETE FROM reactions WHERE message_id = ANY(gone);
    DELETE FROM pins WHERE message_id = ANY(gone);
    DELETE FROM ai_answers WHERE message_id = ANY(gone);
    DELETE FROM ai_questions WHERE message_id = ANY(gone);
    RETURN NULL;
END $$;
CREATE TRIGGER delete_ai_answers AFTER UPDATE OF deleted_at ON messages
    FOR EACH ROW
    -- The answers that this deletes need no round of their own.
    WHEN (OLD.deleted_at IS NULL AND NEW.deleted_at IS NOT NULL AND pg_trigger_depth() = 0)
    EXECUTE FUNCTION delete_ai_answers();
