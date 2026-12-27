-- The color that apps write the names of a role's holders in, as 0xRRGGBB. Empty means none.
-- The role that everyone has never gets one.
ALTER TABLE roles
    ADD COLUMN color integer CHECK (color BETWEEN 0 AND 16777215),
    ADD CHECK (color IS NULL OR position > 0);
