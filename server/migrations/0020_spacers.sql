-- Rows in the channel list that nobody can open: a gap, a line, or a heading. They share one
-- order with the channels of their group, or with those outside every group.
CREATE TABLE spacers (
    id uuid PRIMARY KEY,
    server_id uuid NOT NULL REFERENCES servers ON DELETE CASCADE,
    group_id uuid REFERENCES channel_groups ON DELETE CASCADE,
    position integer NOT NULL,
    -- Whether it stands among the text channels or the voice channels.
    kind text NOT NULL CHECK (kind IN ('text', 'voice')),
    style text NOT NULL CHECK (style IN ('gap', 'line', 'heading')),
    -- What a heading says. Empty for the others.
    text text NOT NULL,
    align text NOT NULL CHECK (align IN ('left', 'center', 'right')),
    CHECK ((style = 'heading') = (text <> ''))
);
CREATE INDEX ON spacers (server_id);
CREATE INDEX ON spacers (group_id);

-- How a channel looks in the list.
ALTER TABLE channels
    ADD COLUMN emoji text,
    ADD COLUMN color integer CHECK (color BETWEEN 0 AND 16777215);
