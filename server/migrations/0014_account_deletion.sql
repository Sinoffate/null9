-- Nobody can sign in to such an account any more. Its messages and files are being
-- erased, a few at a time, and then this row goes too.
ALTER TABLE users ADD COLUMN being_deleted boolean NOT NULL DEFAULT false;
CREATE INDEX ON users (id) WHERE being_deleted;

-- When an account is deleted, its messages become empty records without an author.
ALTER TABLE messages
    ALTER COLUMN author_id DROP NOT NULL,
    DROP CONSTRAINT messages_author_id_fkey,
    ADD FOREIGN KEY (author_id) REFERENCES users ON DELETE SET NULL,
    ADD CONSTRAINT only_deleted_messages_lack_an_author
        CHECK (author_id IS NOT NULL OR deleted_at IS NOT NULL);

-- Without an actor, this tells what the server did by itself from what was done by
-- someone whose account is gone.
ALTER TABLE log ADD COLUMN by_server boolean NOT NULL DEFAULT false;
UPDATE log SET by_server = true WHERE actor_id IS NULL AND action = 'role_withheld';
