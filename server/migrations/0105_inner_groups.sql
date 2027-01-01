-- A group can lie in another one. Only one level deep, which the server checks.
ALTER TABLE channel_groups
    ADD COLUMN parent_id uuid,
    -- Whether it uses the overrides of the group around it instead of having its own.
    ADD COLUMN follows_parent boolean NOT NULL DEFAULT false,
    ADD FOREIGN KEY (server_id, parent_id) REFERENCES channel_groups (server_id, id)
        ON DELETE SET NULL (parent_id),
    ADD CHECK (parent_id <> id),
    -- Also stops a group from being deleted while one in it still relies on it.
    ADD CHECK (NOT follows_parent OR parent_id IS NOT NULL);
CREATE INDEX ON channel_groups (parent_id);
