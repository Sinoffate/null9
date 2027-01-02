-- Things that people said, kept for the server.
CREATE TABLE quotes (
    id uuid PRIMARY KEY,
    server_id uuid NOT NULL REFERENCES servers ON DELETE CASCADE,
    -- A quote from a message only points to it, so that it changes and goes with it.
    message_id uuid UNIQUE REFERENCES messages ON DELETE CASCADE,
    -- For one that was typed by hand: who said it, the words, and when.
    user_id uuid REFERENCES users ON DELETE CASCADE,
    body text,
    said_at timestamptz,
    -- Empty once their account is deleted.
    saved_by uuid REFERENCES users ON DELETE SET NULL,
    saved_at timestamptz NOT NULL DEFAULT now(),
    -- Whether the person quoted knows of it.
    seen boolean NOT NULL DEFAULT false,
    CHECK (num_nonnulls(user_id, body, said_at) = CASE WHEN message_id IS NULL THEN 3 ELSE 0 END)
);
CREATE INDEX ON quotes (server_id);
CREATE INDEX ON quotes (server_id) WHERE NOT seen;
CREATE INDEX ON quotes (user_id);
CREATE INDEX ON quotes (saved_by);

-- Typed quotes about someone else, which wait for that person's yes. Only the two of them know
-- of it. Once there is an answer the words go, but the row stays: it counts for how often
-- someone may ask, and keeps a no from looking different to whoever asked.
CREATE TABLE quote_questions (
    -- Also the id of the quote after a yes.
    id uuid PRIMARY KEY,
    server_id uuid NOT NULL REFERENCES servers ON DELETE CASCADE,
    user_id uuid NOT NULL REFERENCES users ON DELETE CASCADE,
    body text,
    said_at timestamptz NOT NULL,
    asked_by uuid NOT NULL REFERENCES users ON DELETE CASCADE,
    asked_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX ON quote_questions (server_id, user_id) WHERE body IS NOT NULL;
CREATE INDEX ON quote_questions (asked_by, user_id);
CREATE INDEX ON quote_questions (user_id);
CREATE INDEX ON quote_questions (asked_at);

-- Messages whose author took the quote out. Nobody can save them again.
CREATE TABLE refused_quotes (
    message_id uuid PRIMARY KEY REFERENCES messages ON DELETE CASCADE
);

-- Whether others may quote this person in this server.
ALTER TABLE members ADD COLUMN quotable boolean NOT NULL DEFAULT true;
