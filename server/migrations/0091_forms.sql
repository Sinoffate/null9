-- What a channel asks for in a new message.
CREATE TABLE forms (
    id uuid PRIMARY KEY,
    channel_id uuid NOT NULL REFERENCES channels ON DELETE CASCADE,
    name text NOT NULL,
    -- In order, each with an id that it keeps when the form changes.
    fields jsonb NOT NULL,
    -- Grows with each change, so that nobody fills in or overwrites an older one.
    version integer NOT NULL DEFAULT 1
);
CREATE INDEX ON forms (channel_id);

-- Whether a new message there needs a form. Threads are free.
ALTER TABLE channels ADD COLUMN form_only boolean NOT NULL DEFAULT false;

-- The filled in form, with the names that it had then. The body says the same as text.
ALTER TABLE messages ADD COLUMN form jsonb;
