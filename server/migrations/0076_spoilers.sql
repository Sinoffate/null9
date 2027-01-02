-- Files that the app covers until someone asks to see them. It covers them in their own shape.
ALTER TABLE files
    ADD COLUMN spoiler_width integer CHECK (spoiler_width BETWEEN 1 AND 16384),
    ADD COLUMN spoiler_height integer CHECK (spoiler_height BETWEEN 1 AND 16384),
    ADD CHECK ((spoiler_width IS NULL) = (spoiler_height IS NULL));
