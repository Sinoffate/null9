-- Whiteboards in voice channels. Whoever runs the server can read them.
CREATE TABLE boards (
    id uuid PRIMARY KEY,
    channel_id uuid NOT NULL REFERENCES channels ON DELETE CASCADE,
    name text NOT NULL,
    -- Who chose that name. Both are empty once their account is deleted.
    named_by uuid REFERENCES users ON DELETE SET NULL,
    opened_by uuid REFERENCES users ON DELETE SET NULL,
    grid boolean NOT NULL,
    is_open boolean NOT NULL DEFAULT true,
    -- The others are deleted when they close.
    kept boolean NOT NULL DEFAULT false,
    -- Goes up with everything that is drawn or taken away.
    last_position bigint NOT NULL DEFAULT 0,
    created_at timestamptz NOT NULL DEFAULT now(),
    opened_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX ON boards (channel_id);
CREATE UNIQUE INDEX ON boards (channel_id) WHERE is_open;
CREATE INDEX ON boards (named_by);
CREATE INDEX ON boards (opened_by);

CREATE TABLE board_shapes (
    board_id uuid NOT NULL REFERENCES boards ON DELETE CASCADE,
    -- Chosen by the app that drew it.
    id uuid NOT NULL,
    -- The higher one lies on top.
    position bigint NOT NULL,
    author_id uuid NOT NULL REFERENCES users ON DELETE CASCADE,
    -- What it counts towards the most that a board holds.
    size integer NOT NULL,
    shape jsonb NOT NULL,
    -- Set while it is taken away, so that whoever did that can undo it. The later one is
    -- higher.
    removed_at bigint,
    removed_by uuid REFERENCES users ON DELETE SET NULL,
    PRIMARY KEY (board_id, id)
);
CREATE INDEX ON board_shapes (author_id);
CREATE INDEX ON board_shapes (removed_by);

-- What has been done already, because an app sends a change again when it lost its
-- connection before it heard back.
CREATE TABLE board_changes (
    board_id uuid NOT NULL REFERENCES boards ON DELETE CASCADE,
    id uuid NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (board_id, id)
);
CREATE INDEX ON board_changes (created_at);

-- The picture under a board is a file, so that it counts towards the same limits.
ALTER TABLE files
    ADD COLUMN board_id uuid UNIQUE REFERENCES boards ON DELETE CASCADE,
    ADD CHECK (board_id IS NULL OR message_id IS NULL);
