-- What the role, channel or group of an entry was called at that moment, because it may be
-- renamed or deleted later. Never a person's name: an account that is deleted takes its name
-- with it.
ALTER TABLE log
    ADD COLUMN role_name text,
    ADD COLUMN place_name text;
