ALTER TABLE users ADD COLUMN accepts_pokes boolean NOT NULL DEFAULT true;

-- Poking someone is a new permission, number 45. Everyone starts with it.
UPDATE roles SET permissions = permissions | (1::bigint << 45) WHERE position = 0;
