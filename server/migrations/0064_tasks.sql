-- What people in a text channel want to get done.
CREATE TABLE tasks (
    id uuid PRIMARY KEY,
    server_id uuid NOT NULL,
    channel_id uuid NOT NULL,
    -- Goes up with every change, so that nobody overwrites one that they have not seen.
    version integer NOT NULL DEFAULT 1,
    -- Empty once it had to be erased.
    title text NOT NULL,
    -- Who wrote the title. It goes with their account.
    title_by uuid REFERENCES users ON DELETE SET NULL,
    -- The message that it came from. Messages stay as empty records, so this has to be
    -- emptied when one is deleted.
    message_id uuid REFERENCES messages,
    message_deleted boolean NOT NULL DEFAULT false,
    -- The title has words from that message, and goes with it.
    is_copied boolean NOT NULL DEFAULT false,
    made_by uuid REFERENCES users ON DELETE SET NULL,
    made_at timestamptz NOT NULL DEFAULT now(),
    assigned_to uuid REFERENCES users ON DELETE SET NULL,
    -- Who gave it to that person, and when, until they have seen it.
    given_by uuid REFERENCES users ON DELETE SET NULL,
    given_at timestamptz,
    due date,
    done_at timestamptz,
    -- The number of the event that told apps that it was done. Orders those that are.
    done_seq bigint,
    FOREIGN KEY (server_id, channel_id) REFERENCES channels (server_id, id) ON DELETE CASCADE,
    CHECK ((done_at IS NULL) = (done_seq IS NULL)),
    CHECK (message_id IS NOT NULL OR NOT is_copied)
);
CREATE INDEX ON tasks (channel_id, id) WHERE done_at IS NULL;
CREATE INDEX ON tasks (channel_id, done_seq) WHERE done_at IS NOT NULL;
CREATE INDEX ON tasks (server_id, channel_id);
CREATE INDEX ON tasks (message_id);
CREATE INDEX ON tasks (title_by);
CREATE INDEX ON tasks (made_by);
CREATE INDEX ON tasks (assigned_to);
CREATE INDEX ON tasks (given_by);

-- The history of each task. It never says what a title was.
CREATE TABLE task_changes (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    task_id uuid NOT NULL REFERENCES tasks ON DELETE CASCADE,
    what text NOT NULL
        CHECK (what IN ('made', 'title', 'due', 'given', 'freed', 'left', 'done', 'reopened')),
    -- Empty once their account is deleted, and when the server did it.
    changed_by uuid REFERENCES users ON DELETE SET NULL,
    -- Who it was given to, or who left.
    person_id uuid REFERENCES users ON DELETE SET NULL,
    changed_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX ON task_changes (task_id, id);
CREATE INDEX ON task_changes (changed_by);
CREATE INDEX ON task_changes (person_id);
