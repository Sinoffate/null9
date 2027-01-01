-- The host is also warned about the nightly backups, the weekly test of one, and their copy on
-- a second disk.
ALTER TABLE health_warnings
    DROP CONSTRAINT health_warnings_about_check,
    ADD CONSTRAINT health_warnings_about_check CHECK (
        about IN ('files', 'database', 'memory', 'upload', 'backup', 'backup_test', 'backup_copy')
    );
