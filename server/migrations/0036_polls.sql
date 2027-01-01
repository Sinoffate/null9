-- A message with a question, which is its body, and answers to choose from.
CREATE TABLE polls (
    message_id uuid PRIMARY KEY REFERENCES messages ON DELETE CASCADE,
    -- Whether one person can choose more than one answer.
    several boolean NOT NULL,
    -- Moves to an earlier time when whoever made it ends it.
    ends_at timestamptz NOT NULL
);
CREATE TABLE poll_answers (
    message_id uuid NOT NULL REFERENCES polls ON DELETE CASCADE,
    position smallint NOT NULL,
    text text NOT NULL,
    PRIMARY KEY (message_id, position)
);
CREATE TABLE poll_votes (
    message_id uuid NOT NULL,
    position smallint NOT NULL,
    user_id uuid NOT NULL REFERENCES users ON DELETE CASCADE,
    created_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (message_id, position, user_id),
    FOREIGN KEY (message_id, position) REFERENCES poll_answers ON DELETE CASCADE
);
CREATE INDEX ON poll_votes (user_id);
