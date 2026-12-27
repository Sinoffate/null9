-- Whether the owner lets people record calls on their own devices.
ALTER TABLE servers ADD COLUMN recording_allowed boolean NOT NULL DEFAULT true;
