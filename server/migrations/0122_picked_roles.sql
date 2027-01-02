-- Roles that people may give themselves on the welcome page. The rules are in src/self_roles.rs.
ALTER TABLE roles ADD COLUMN self_pick boolean NOT NULL DEFAULT false;

-- What the page asks, in this order. Nobody's answers are stored.
CREATE TABLE welcome_questions (
    server_id uuid NOT NULL REFERENCES welcome ON DELETE CASCADE,
    position integer NOT NULL,
    words text NOT NULL,
    PRIMARY KEY (server_id, position)
);
CREATE TABLE welcome_answers (
    server_id uuid NOT NULL,
    question integer NOT NULL,
    position integer NOT NULL,
    words text NOT NULL,
    -- Empty for an answer that gives no role. One that gives a role goes with it.
    role_id uuid REFERENCES roles ON DELETE CASCADE,
    PRIMARY KEY (server_id, question, position),
    FOREIGN KEY (server_id, question) REFERENCES welcome_questions ON DELETE CASCADE
);
CREATE INDEX ON welcome_answers (role_id);
