-- The words in a picture, as the sender's own device read them. In a table of its own, so that
-- nothing that reads files or messages takes them along. They go with the file.
CREATE TABLE picture_words (
    file_id uuid PRIMARY KEY REFERENCES files ON DELETE CASCADE,
    words text NOT NULL,
    -- Once as they are, and once with paths and file names taken apart. Otherwise
    -- `/registry/services` counts as one word, and nobody finds it by `services`.
    search tsvector NOT NULL GENERATED ALWAYS AS (
        to_tsvector('simple', words)
            || to_tsvector('simple', translate(words, './\:@=_-', '        '))) STORED
);
CREATE INDEX picture_words_search ON picture_words USING gin (search);
