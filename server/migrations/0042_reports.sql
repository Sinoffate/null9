-- What people report to moderators, or to whoever runs the server. Who may read a report is
-- decided in one place, `reports::readable`.
CREATE TABLE reports (
    id uuid PRIMARY KEY,
    -- What people see. Random, because a gap in running numbers would give away a report that
    -- the reader may not know about.
    code text NOT NULL UNIQUE,
    -- Empty for a report to the host whose server was deleted since.
    server_id uuid REFERENCES servers ON DELETE CASCADE,
    -- Only a command on the machine reads these. No app ever learns that they exist.
    for_host boolean NOT NULL,
    kind text NOT NULL CHECK (kind IN ('message', 'file', 'person', 'private_message')),
    -- Whom it is about. Empty once their account is deleted.
    user_id uuid REFERENCES users ON DELETE SET NULL,
    -- Only for the host, who may have to name the person after the account is gone.
    username text CHECK (username IS NULL OR for_host),
    -- The highest role they had then, so that leaving opens it to nobody.
    rank_role_id uuid REFERENCES roles ON DELETE SET NULL,
    -- Where it was written, or the voice channel where something was said.
    channel_id uuid,
    -- Whether everyone could see that channel when it was deleted. As in `log`.
    was_open boolean NOT NULL DEFAULT false,
    message_id uuid REFERENCES messages ON DELETE SET NULL,
    file_id uuid,
    -- The message as it was when it was reported.
    body text NOT NULL,
    sent_at timestamptz,
    -- What whoever reported it says was written in private messages. The server can't check it.
    excerpt text[] NOT NULL,
    created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    taken_by uuid REFERENCES users ON DELETE SET NULL,
    taken_at timestamptz,
    -- The reason for which a moderator passed it on to the host.
    passed_on_as text,
    -- Only the host sees who that was.
    passed_on_by uuid REFERENCES users ON DELETE SET NULL,
    closed_at timestamptz,
    closed_by uuid REFERENCES users ON DELETE SET NULL,
    outcome text,
    note text NOT NULL DEFAULT '',
    -- When it was closed for the first time, which is when whoever reported it was told.
    handled_at timestamptz,
    -- After this, a report to the host is erased with everything it keeps.
    keep_until timestamptz,
    CHECK (for_host = (keep_until IS NOT NULL)),
    CHECK (for_host OR server_id IS NOT NULL)
);
CREATE INDEX ON reports (server_id, created_at);
CREATE INDEX ON reports (user_id);
CREATE INDEX ON reports (taken_by);
CREATE INDEX ON reports (closed_by);
CREATE INDEX ON reports (passed_on_by);
CREATE INDEX ON reports (message_id);
CREATE INDEX ON reports (rank_role_id);

-- Who sent a report. Several people can report the same thing. No app ever gets these ids.
CREATE TABLE report_senders (
    report_id uuid NOT NULL REFERENCES reports ON DELETE CASCADE,
    user_id uuid REFERENCES users ON DELETE SET NULL,
    reason text NOT NULL,
    words text NOT NULL,
    created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    UNIQUE (report_id, user_id)
);
CREATE INDEX ON report_senders (user_id);

-- The files of a reported message. As long as one is kept here it stays on the disk, but only a
-- command on the machine can open it once the message is gone.
CREATE TABLE report_files (
    report_id uuid NOT NULL REFERENCES reports ON DELETE CASCADE,
    file_id uuid NOT NULL,
    position integer NOT NULL,
    name text NOT NULL,
    size bigint NOT NULL,
    -- False once reports hold too much. `reports::keep_files` decides that.
    kept boolean NOT NULL DEFAULT false,
    PRIMARY KEY (report_id, file_id)
);
CREATE INDEX ON report_files (file_id);

-- Waits for `files::remove_deleted` instead of doing nothing if it is looking at the same file.
CREATE FUNCTION note_unkept_file() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF NOT EXISTS (SELECT FROM files WHERE id = OLD.file_id) THEN
        INSERT INTO removed_files (id) VALUES (OLD.file_id)
            ON CONFLICT (id) DO UPDATE SET id = excluded.id;
    END IF;
    RETURN NULL;
END $$;
CREATE TRIGGER note_unkept_file AFTER DELETE ON report_files
    FOR EACH ROW EXECUTE FUNCTION note_unkept_file();

-- Messages that are hidden because of a report. Everywhere else such a message is a deleted one,
-- so that nothing that reads messages can forget to leave it out.
CREATE TABLE hidden_messages (
    message_id uuid PRIMARY KEY REFERENCES messages ON DELETE CASCADE,
    report_id uuid NOT NULL REFERENCES reports ON DELETE CASCADE,
    body text NOT NULL,
    -- As in `messages`.
    emoji jsonb,
    roll jsonb,
    -- What was asked, but no votes. Empty for a message without a poll.
    poll jsonb,
    form jsonb,
    -- The days that people were asked about, but no answers.
    free_times jsonb,
    -- The rows in `files`, as they were. If a later migration adds a column there that can't be
    -- empty, it has to add it in here too, or these can't be shown again.
    files jsonb NOT NULL
);
CREATE INDEX ON hidden_messages (report_id);

-- Each time someone looked at a report to the host.
CREATE TABLE report_openings (
    report_id uuid NOT NULL REFERENCES reports ON DELETE CASCADE,
    opened_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    what text NOT NULL
);
CREATE INDEX ON report_openings (report_id);

-- An entry about a report is only for those who can read that report.
ALTER TABLE log ADD COLUMN report_id uuid REFERENCES reports ON DELETE CASCADE;
CREATE INDEX ON log (report_id) WHERE report_id IS NOT NULL;

-- Handling reports is a new permission, number 49. No role gets it here: reports hold private
-- things about people, so an owner or administrator decides who reads them.
