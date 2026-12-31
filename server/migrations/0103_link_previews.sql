-- What the page behind a link in a message says about itself. The author's app looked, and
-- this server never does.
CREATE TABLE link_previews (
    id uuid PRIMARY KEY,
    message_id uuid NOT NULL REFERENCES messages ON DELETE CASCADE,
    server_id uuid NOT NULL REFERENCES servers ON DELETE CASCADE,
    -- As it stands in the message.
    url text NOT NULL,
    title text NOT NULL,
    description text NOT NULL,
    -- A small PNG. Empty without one, and once there are many newer ones in the server.
    picture bytea,
    width integer NOT NULL,
    height integer NOT NULL,
    UNIQUE (message_id, url)
);
-- A PNG is compressed already.
ALTER TABLE link_previews ALTER COLUMN picture SET STORAGE EXTERNAL;
CREATE INDEX ON link_previews (server_id, id) WHERE picture IS NOT NULL;
-- For deleting a server.
CREATE INDEX ON link_previews (server_id);

ALTER TABLE servers ADD COLUMN link_previews boolean NOT NULL DEFAULT true;
