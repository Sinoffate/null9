-- What messages in channels said before someone changed them.
CREATE TABLE earlier_texts (
    id uuid PRIMARY KEY,
    -- Messages stay as empty records when they are deleted, so these have to be deleted then.
    message_id uuid NOT NULL REFERENCES messages ON DELETE CASCADE,
    seq bigint GENERATED ALWAYS AS IDENTITY,
    -- Empty once the author or a moderator took it out. The row stays and says so.
    body text,
    emoji jsonb,
    -- When the message began to say this.
    written_at timestamptz NOT NULL,
    CHECK (body IS NOT NULL OR emoji IS NULL)
);
CREATE INDEX ON earlier_texts (message_id, seq);

ALTER TABLE servers ADD COLUMN earlier_texts_kept boolean NOT NULL DEFAULT true;
