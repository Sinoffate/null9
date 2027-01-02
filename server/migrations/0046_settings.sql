-- What a person chose in the app, for all of their devices. Only the app knows what the
-- names and values mean.
CREATE TABLE settings (
    user_id uuid NOT NULL REFERENCES users ON DELETE CASCADE,
    name text NOT NULL,
    -- JSON. `null` for one that is back to normal, so that no device brings back its old one.
    value text NOT NULL,
    -- Higher for a later change.
    change bigint NOT NULL GENERATED ALWAYS AS IDENTITY,
    PRIMARY KEY (user_id, name)
);
