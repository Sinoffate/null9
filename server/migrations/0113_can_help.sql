-- What members say they can help with, on one server. Goes with the membership.
CREATE TABLE help_topics (
    -- Sorts by when it was added.
    id uuid PRIMARY KEY,
    server_id uuid NOT NULL,
    user_id uuid NOT NULL,
    words text NOT NULL,
    -- A moderator took it off. Only the person still sees it, until they have read that.
    taken_off boolean NOT NULL DEFAULT false,
    FOREIGN KEY (server_id, user_id) REFERENCES members ON DELETE CASCADE
);
CREATE INDEX ON help_topics (server_id, user_id);

-- Whether the person doesn't want to be asked for now. Others then don't see their topics.
ALTER TABLE members ADD COLUMN no_help_now boolean NOT NULL DEFAULT false;
