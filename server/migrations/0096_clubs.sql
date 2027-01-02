-- A game that a group finishes together, each in their own time, in a text channel.
CREATE TABLE clubs (
    id uuid PRIMARY KEY,
    server_id uuid NOT NULL,
    channel_id uuid NOT NULL,
    -- Goes up when the title or the parts change, so that nobody overwrites what they have
    -- not seen.
    version integer NOT NULL DEFAULT 1,
    -- Empty once whoever wrote it deleted their account.
    title text NOT NULL,
    title_by uuid REFERENCES users ON DELETE SET NULL,
    made_by uuid REFERENCES users ON DELETE SET NULL,
    made_at timestamptz NOT NULL DEFAULT now(),
    -- One that is over stays as long as it has talks, which need its title.
    ended_at timestamptz,
    FOREIGN KEY (server_id, channel_id) REFERENCES channels (server_id, id) ON DELETE CASCADE,
    UNIQUE (id, server_id)
);
CREATE INDEX ON clubs (channel_id) WHERE ended_at IS NULL;
CREATE INDEX ON clubs (server_id, channel_id);
CREATE INDEX ON clubs (title_by);
CREATE INDEX ON clubs (made_by);

CREATE TABLE club_parts (
    id uuid PRIMARY KEY,
    club_id uuid NOT NULL REFERENCES clubs ON DELETE CASCADE,
    -- From 0. A part that was taken out keeps the place that it had.
    position integer NOT NULL,
    -- May be empty.
    name text NOT NULL,
    name_by uuid REFERENCES users ON DELETE SET NULL,
    -- The message that starts the talk about it, once someone wrote there.
    root_id uuid UNIQUE REFERENCES messages ON DELETE CASCADE,
    -- Taken out of the club. The row stays, because its talk is still closed for people.
    removed boolean NOT NULL DEFAULT false,
    UNIQUE (id, club_id),
    CHECK (root_id IS NOT NULL OR NOT removed)
);
CREATE INDEX ON club_parts (club_id);
CREATE INDEX ON club_parts (name_by);

-- Who plays along. Their rows go when they leave the club or the server.
CREATE TABLE club_people (
    club_id uuid NOT NULL,
    server_id uuid NOT NULL,
    user_id uuid NOT NULL,
    -- Whether others may see which parts they have finished.
    shares boolean NOT NULL DEFAULT false,
    joined_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (club_id, user_id),
    FOREIGN KEY (club_id, server_id) REFERENCES clubs (id, server_id) ON DELETE CASCADE,
    FOREIGN KEY (server_id, user_id) REFERENCES members ON DELETE CASCADE
);
CREATE INDEX ON club_people (server_id, user_id);

-- The parts that someone has finished. Without a time, which nobody needs to know.
CREATE TABLE club_marks (
    part_id uuid NOT NULL,
    club_id uuid NOT NULL,
    user_id uuid NOT NULL,
    PRIMARY KEY (part_id, user_id),
    FOREIGN KEY (part_id, club_id) REFERENCES club_parts (id, club_id) ON DELETE CASCADE,
    FOREIGN KEY (club_id, user_id) REFERENCES club_people ON DELETE CASCADE
);
CREATE INDEX ON club_marks (club_id, user_id);

-- The talks that someone opened without having finished the part, also without playing along.
CREATE TABLE club_opens (
    part_id uuid NOT NULL REFERENCES club_parts ON DELETE CASCADE,
    server_id uuid NOT NULL,
    user_id uuid NOT NULL,
    PRIMARY KEY (part_id, user_id),
    FOREIGN KEY (server_id, user_id) REFERENCES members ON DELETE CASCADE
);
CREATE INDEX ON club_opens (server_id, user_id);

-- The message that starts a talk comes from no person. Its text is made from the part.
-- Neither does what the server itself writes, which has a kind of its own since 0082.
ALTER TABLE messages
    ADD COLUMN is_talk boolean NOT NULL DEFAULT false,
    DROP CONSTRAINT only_deleted_messages_lack_an_author,
    ADD CONSTRAINT only_deleted_messages_and_talks_lack_an_author
        CHECK (author_id IS NOT NULL OR deleted_at IS NOT NULL OR is_talk OR kind <> 'message'),
    ADD CHECK (kind = 'message' OR NOT is_talk);
