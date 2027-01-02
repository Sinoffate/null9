-- Pictures that stand alone as a message. A server keeps them next to its GIFs, so everything
-- that stores, counts, copies and removes those covers them too.
ALTER TABLE gifs
    ADD COLUMN is_sticker boolean NOT NULL DEFAULT false,
    -- The file in a channel that it was made from. It may be gone by now.
    ADD COLUMN made_from uuid,
    -- Who posted that file. They can take the sticker back, and it goes with their account.
    ADD COLUMN poster_id uuid REFERENCES users ON DELETE CASCADE,
    -- They know about it.
    ADD COLUMN poster_saw boolean NOT NULL DEFAULT false,
    -- Someone in it took it off. It is erased a moment later, unless they undo it. Who it was
    -- is not kept.
    ADD COLUMN taken_off_at timestamptz,
    ADD CONSTRAINT gifs_sticker_check CHECK (is_sticker
        OR made_from IS NULL AND poster_id IS NULL AND NOT poster_saw AND taken_off_at IS NULL);
CREATE INDEX ON gifs (poster_id) WHERE poster_id IS NOT NULL;
CREATE INDEX ON gifs (taken_off_at) WHERE taken_off_at IS NOT NULL;
-- The name is what people search for, and what a screen reader says.
CREATE UNIQUE INDEX gifs_sticker_name ON gifs (server_id, lower(name)) WHERE is_sticker;

-- Both are empty for most files, also in messages that were hidden before this.
ALTER TABLE files
    -- True if `gif_id` is a sticker. It outlasts the sticker, so that apps can say what is gone.
    ADD COLUMN is_sticker boolean,
    -- No sticker may be made from this picture any more: 'poster' if the person who posted it
    -- took one back, and only they can make another. 'shown' if someone in it took one off.
    ADD COLUMN sticker_refused text CHECK (sticker_refused IN ('poster', 'shown'));
