-- Where members can ask for films and series. The server only passes the address on and never
-- contacts it.
ALTER TABLE servers ADD COLUMN seerr_address text CHECK (length(seerr_address) <= 270);
