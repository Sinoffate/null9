-- Whether the list of people leaves a role out when it puts those who are online under their
-- highest role. It hides nothing from anyone who asks for the roles. The role that everyone has
-- is never a group of its own.
ALTER TABLE roles
    ADD COLUMN hidden_in_list boolean NOT NULL DEFAULT false,
    ADD CHECK (NOT hidden_in_list OR position > 0);
