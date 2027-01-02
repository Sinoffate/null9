//! What moderators do with reports: look at them, take one, hide what it is about, pass it on to
//! the host and write down the outcome.

use axum::http::StatusCode;
use serde::{Deserialize, Serialize};
use sqlx::{PgConnection, types::JsonValue};
use time::OffsetDateTime;
use uuid::Uuid;

use super::{HOST_DAYS, Kind, Reason, abandoned, host, keep_files, readable, tell_readers};
use crate::{
    App,
    access::Access,
    auth::Caller,
    error::{Error, Result, invalid},
    events::{self, Event, Personal},
    extract::{Json, Path, Query},
    file_versions,
    files::File,
    free_times, game_votes, incidents,
    log::{self, Entry},
    messages::{self, Message},
    overrides::{self, Place},
    permissions::Permissions,
    picture_words, players, polls, text, wall,
};

type State = axum::extract::State<App>;

const PAGE: i64 = 50;

/// What moderators see. It never says who sent the report or how many did.
#[derive(Serialize, sqlx::FromRow)]
pub struct Shown {
    code: String,
    kind: Kind,
    #[serde(with = "time::serde::rfc3339")]
    created_at: OffsetDateTime,
    /// Each reason that was given.
    reasons: Vec<Reason>,
    /// What the people who reported it added.
    words: Vec<String>,
    /// Empty once the account is deleted.
    user_id: Option<Uuid>,
    channel_id: Option<Uuid>,
    message_id: Option<Uuid>,
    file_id: Option<Uuid>,
    /// The message as it was when it was reported.
    body: String,
    #[serde(with = "time::serde::rfc3339::option")]
    sent_at: Option<OffsetDateTime>,
    /// All files of the message. They can be opened only while the message is there.
    files: sqlx::types::Json<Vec<File>>,
    /// What someone claims that the person wrote in private messages. Nobody can check it.
    excerpt: Vec<String>,
    /// Whether the message can still be read in its channel.
    is_there: bool,
    /// Whether it was hidden because of this report.
    is_hidden: bool,
    taken_by: Option<Uuid>,
    #[serde(with = "time::serde::rfc3339::option")]
    closed_at: Option<OffsetDateTime>,
    closed_by: Option<Uuid>,
    outcome: Option<Outcome>,
    note: String,
}

#[derive(Deserialize)]
pub struct Wanted {
    #[serde(default)]
    closed: bool,
    /// The code of the last report on the page before.
    before: Option<String>,
}

#[derive(Serialize)]
pub struct Page {
    reports: Vec<Shown>,
    has_more: bool,
    /// Open ones that nobody has taken.
    new: i64,
    people: Vec<log::Person>,
}

/// Newest first. What the caller may not know about is left out before anything is counted.
pub async fn list(
    app: State,
    caller: Caller,
    Path(server_id): Path<Uuid>,
    Query(wanted): Query<Wanted>,
) -> Result<Json<Page>> {
    let mut db = app.db.acquire().await?;
    let access = Access::load(&mut db, server_id, caller.user_id).await?;
    access.require(Permissions::HANDLE_REPORTS)?;
    let ids = readable(&mut db, &access, None).await?;
    let abandoned = abandoned(&mut db, server_id, &ids).await?;
    let mut reports: Vec<Shown> = sqlx::query_as(
        "SELECT r.code, r.kind, r.created_at, r.user_id, r.channel_id, r.message_id, r.file_id,
             r.body, r.sent_at, r.excerpt, r.closed_at, r.closed_by, r.outcome, r.note,
             CASE WHEN r.id <> ALL($5) THEN r.taken_by END AS taken_by,
             ARRAY(SELECT reason FROM report_senders WHERE report_id = r.id
                   GROUP BY reason ORDER BY min(created_at)) AS reasons,
             ARRAY(SELECT words FROM report_senders WHERE report_id = r.id AND words <> ''
                   GROUP BY words ORDER BY min(created_at)) AS words,
             coalesce((SELECT json_agg(json_build_object('id', f.file_id, 'name', f.name,
                     'size', f.size) ORDER BY f.position, f.file_id DESC)
                 FROM report_files f WHERE f.report_id = r.id), '[]') AS files,
             EXISTS (SELECT FROM messages m WHERE m.id = r.message_id AND m.deleted_at IS NULL)
                 AS is_there,
             EXISTS (SELECT FROM hidden_messages h WHERE h.report_id = r.id) AS is_hidden
         FROM reports r
         WHERE r.id = ANY($1) AND (r.closed_at IS NOT NULL) = $2
             AND ($3::text IS NULL OR (r.created_at, r.id) < (
                 SELECT created_at, id FROM reports WHERE code = $3 AND id = ANY($1)))
         ORDER BY r.created_at DESC, r.id DESC LIMIT $4",
    )
    .bind(&ids)
    .bind(wanted.closed)
    .bind(wanted.before)
    .bind(PAGE + 1)
    .bind(&abandoned)
    .fetch_all(&mut *db)
    .await?;
    let has_more = reports.len() as i64 > PAGE;
    reports.truncate(PAGE as usize);
    let new = sqlx::query_scalar(
        "SELECT count(*) FROM reports
         WHERE id = ANY($1) AND closed_at IS NULL AND (taken_by IS NULL OR id = ANY($2))",
    )
    .bind(&ids)
    .bind(&abandoned)
    .fetch_one(&mut *db)
    .await?;
    let people = reports.iter().flat_map(|r| [r.user_id, r.taken_by, r.closed_by]).flatten();
    let people = log::people(&mut db, people.collect()).await?;
    Ok(Json(Page { reports, has_more, new, people }))
}

#[derive(sqlx::FromRow)]
struct Report {
    id: Uuid,
    code: String,
    user_id: Option<Uuid>,
    channel_id: Option<Uuid>,
    message_id: Option<Uuid>,
    taken_by: Option<Uuid>,
    is_closed: bool,
    is_hidden: bool,
}

/// Locks the server and finds a report that the caller can read.
async fn lock(
    db: &mut PgConnection,
    server_id: Uuid,
    caller: Caller,
    code: &str,
) -> Result<(Access, Report)> {
    // Checked before the lock as well, so that others cannot make members wait.
    let access = Access::load(db, server_id, caller.user_id).await?;
    access.require(Permissions::HANDLE_REPORTS)?;
    let access = overrides::lock(db, server_id, caller).await?;
    access.require(Permissions::HANDLE_REPORTS)?;
    let ids = readable(db, &access, None).await?;
    let mut report: Report = sqlx::query_as(
        "SELECT id, code, user_id, channel_id, message_id, taken_by,
             closed_at IS NOT NULL AS is_closed,
             EXISTS (SELECT FROM hidden_messages h WHERE h.report_id = r.id) AS is_hidden
         FROM reports r WHERE code = $1 AND id = ANY($2)",
    )
    .bind(code)
    .bind(ids)
    .fetch_one(&mut *db)
    .await?;
    if !abandoned(db, server_id, &[report.id]).await?.is_empty() {
        report.taken_by = None;
    }
    Ok((access, report))
}

async fn lock_open(
    db: &mut PgConnection,
    server_id: Uuid,
    caller: Caller,
    code: &str,
) -> Result<(Access, Report)> {
    let (access, report) = lock(db, server_id, caller, code).await?;
    if report.is_closed {
        return Err(Error::Conflict("Someone already closed this report."));
    }
    Ok((access, report))
}

impl Report {
    fn entry(&self, action: &'static str) -> Entry {
        Entry::new(action)
            .report(self.id)
            .person(self.user_id)
            .place(self.channel_id.map(Place::Channel))
            .detail("code", &self.code)
    }

    /// Hiding takes a message away from everyone, so it takes the same right as deleting it.
    fn require_deleting(&self, access: &Access) -> Result<()> {
        let channel_id = self.channel_id.ok_or(NOTHING_TO_HIDE)?;
        access.require_in(channel_id, Permissions::MANAGE_MESSAGES)
    }
}

const NOTHING_TO_HIDE: Error = Error::Conflict("There is no message to hide any more.");

/// Says that the caller works on it. This locks nothing.
pub async fn take(
    app: State,
    caller: Caller,
    Path((server_id, code)): Path<(Uuid, String)>,
) -> Result<StatusCode> {
    set_taken(&app, caller, server_id, &code, true).await
}

pub async fn let_go(
    app: State,
    caller: Caller,
    Path((server_id, code)): Path<(Uuid, String)>,
) -> Result<StatusCode> {
    set_taken(&app, caller, server_id, &code, false).await
}

async fn set_taken(
    app: &App,
    caller: Caller,
    server_id: Uuid,
    code: &str,
    taken: bool,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    let (_, report) = lock_open(&mut tx, server_id, caller, code).await?;
    match report.taken_by {
        Some(id) if id != caller.user_id => {
            return Err(Error::Conflict("Someone else has this report."));
        }
        held if held.is_some() == taken => return Ok(StatusCode::NO_CONTENT),
        _ => {}
    }
    sqlx::query(
        "UPDATE reports SET taken_by = $2,
             taken_at = CASE WHEN $2::uuid IS NOT NULL THEN clock_timestamp() END
         WHERE id = $1",
    )
    .bind(report.id)
    .bind(taken.then_some(caller.user_id))
    .execute(&mut *tx)
    .await?;
    tell_readers(&mut tx, server_id, report.id, false).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Takes the message away from everyone, its author too, until it is shown again.
pub async fn hide(
    app: State,
    caller: Caller,
    Path((server_id, code)): Path<(Uuid, String)>,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    let (access, report) = lock_open(&mut tx, server_id, caller, &code).await?;
    report.require_deleting(&access)?;
    if report.is_hidden {
        return Ok(StatusCode::NO_CONTENT);
    }
    let message = find_message(&mut tx, report.message_id).await?;
    let message = message.filter(|message| !message.deleted).ok_or(NOTHING_TO_HIDE)?;
    if message.is_stream && message.stream_ended_at.is_none() {
        return Err(Error::Conflict("That stream is still running."));
    }
    if !keep_files(&mut tx, &app, report.id).await? {
        return Err(Error::Conflict(
            "There is no room to keep the files of this message while it is hidden. Delete it instead.",
        ));
    }
    put_away(&mut tx, server_id, report.id, &message).await?;
    // Everyone who reads the log sees a deletion like any other. Without it, the gap would give the
    // report away to those who may not know of it.
    messages::deletion_entry(&message).add(&mut tx, &access).await?;
    report.entry("report_hidden").add(&mut tx, &access).await?;
    tell_readers(&mut tx, server_id, report.id, false).await?;
    tx.commit().await?;
    app.wake_file_removal();
    Ok(StatusCode::NO_CONTENT)
}

pub async fn show_again(
    app: State,
    caller: Caller,
    Path((server_id, code)): Path<(Uuid, String)>,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    let (access, report) = lock_open(&mut tx, server_id, caller, &code).await?;
    report.require_deleting(&access)?;
    if !report.is_hidden {
        return Ok(StatusCode::NO_CONTENT);
    }
    bring_back(&app, &mut tx, server_id, report.id).await?;
    report.entry("report_shown").add(&mut tx, &access).await?;
    tell_readers(&mut tx, server_id, report.id, false).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

#[derive(Deserialize)]
pub struct PassOn {
    reason: Reason,
}

/// For what turns out to be one of the two reasons that are only for the host. The report leaves
/// every moderator's list, the caller's too, and the message is hidden at once.
pub async fn pass_on(
    app: State,
    caller: Caller,
    Path((server_id, code)): Path<(Uuid, String)>,
    Json(body): Json<PassOn>,
) -> Result<StatusCode> {
    if !body.reason.is_for_host() {
        return invalid("Moderators handle reports with this reason themselves.");
    }
    let mut tx = app.db.begin().await?;
    let (access, report) = lock_open(&mut tx, server_id, caller, &code).await?;
    // Before the change, or nobody could be told.
    tell_readers(&mut tx, server_id, report.id, false).await?;
    sqlx::query(
        "UPDATE reports SET for_host = true, passed_on_as = $2, passed_on_by = $4, taken_by = NULL, taken_at = NULL,
             username = (SELECT username FROM users WHERE id = reports.user_id),
             keep_until = now() + make_interval(days => $3)
         WHERE id = $1",
    )
    .bind(report.id)
    .bind(body.reason)
    .bind(HOST_DAYS)
    .bind(caller.user_id)
    .execute(&mut *tx)
    .await?;
    // There may be more room for it now. The message has to go either way.
    keep_files(&mut tx, &app, report.id).await?;
    let hidden = hide_for_host(&mut tx, server_id, report.id, report.message_id).await?;
    if let HostHid::Now(message) = hidden {
        messages::deletion_entry(&message).add(&mut tx, &access).await?;
    }
    tx.commit().await?;
    app.wake_file_removal();
    host::announce();
    Ok(StatusCode::NO_CONTENT)
}

#[derive(Clone, Copy, Serialize, Deserialize, sqlx::Type)]
#[serde(rename_all = "snake_case")]
#[sqlx(type_name = "text", rename_all = "snake_case")]
pub enum Outcome {
    Acted,
    NoRuleBroken,
    NotEnough,
}

/// What becomes of a message that is hidden.
#[derive(Clone, Copy, PartialEq, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Hidden {
    Delete,
    Show,
}

#[derive(Deserialize)]
pub struct Close {
    outcome: Outcome,
    #[serde(default)]
    note: String,
    hidden: Option<Hidden>,
}

pub async fn close(
    app: State,
    caller: Caller,
    Path((server_id, code)): Path<(Uuid, String)>,
    Json(body): Json<Close>,
) -> Result<StatusCode> {
    let note = text::lines("The note", &body.note, 1_000, 20)?;
    let mut tx = app.db.begin().await?;
    let (access, report) = lock_open(&mut tx, server_id, caller, &code).await?;
    let hidden = if report.is_hidden {
        report.require_deleting(&access)?;
        let Some(hidden) = body.hidden else {
            return Err(Error::Conflict(
                "The message is hidden. Choose whether to delete it or to show it again.",
            ));
        };
        Some(hidden)
    } else {
        None
    };
    match hidden {
        Some(Hidden::Show) => bring_back(&app, &mut tx, server_id, report.id).await?,
        Some(Hidden::Delete) => drop_hidden(&mut tx, report.id).await?,
        None => {}
    }
    finish(&mut tx, report.id, Some((caller.user_id, body.outcome, note))).await?;
    report
        .entry("report_closed")
        .detail("outcome", body.outcome)
        .detail("message_deleted", hidden == Some(Hidden::Delete))
        .detail("message_shown", hidden == Some(Hidden::Show))
        .add(&mut tx, &access)
        .await?;
    tell_readers(&mut tx, server_id, report.id, false).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

pub async fn reopen(
    app: State,
    caller: Caller,
    Path((server_id, code)): Path<(Uuid, String)>,
) -> Result<StatusCode> {
    let mut tx = app.db.begin().await?;
    let (access, report) = lock(&mut tx, server_id, caller, &code).await?;
    if !report.is_closed {
        return Ok(StatusCode::NO_CONTENT);
    }
    // The note stays, for whoever looks at it next.
    sqlx::query(
        "UPDATE reports SET closed_at = NULL, closed_by = NULL, outcome = NULL, taken_by = NULL,
             taken_at = NULL WHERE id = $1",
    )
    .bind(report.id)
    .execute(&mut *tx)
    .await?;
    report.entry("report_reopened").add(&mut tx, &access).await?;
    tell_readers(&mut tx, server_id, report.id, false).await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Closes a report, and tells whoever sent it that someone looked at it, and nothing more. Each
/// of them hears that once. `by` is empty for the host.
pub(super) async fn finish(
    db: &mut PgConnection,
    report_id: Uuid,
    by: Option<(Uuid, Outcome, String)>,
) -> Result<()> {
    let senders: Vec<(Uuid, Uuid)> = sqlx::query_as(
        "SELECT s.user_id, r.server_id FROM report_senders s JOIN reports r ON r.id = s.report_id
         WHERE r.id = $1 AND s.user_id IS NOT NULL AND r.server_id IS NOT NULL
             AND (r.handled_at IS NULL OR r.handled_at < s.created_at)",
    )
    .bind(report_id)
    .fetch_all(&mut *db)
    .await?;
    let (closed_by, outcome, note) = match by {
        Some((id, outcome, note)) => (Some(id), Some(outcome), Some(note)),
        None => (None, None, None),
    };
    sqlx::query(
        "UPDATE reports SET closed_at = clock_timestamp(), handled_at = clock_timestamp(),
             closed_by = $2, outcome = $3, note = coalesce($4, note) WHERE id = $1",
    )
    .bind(report_id)
    .bind(closed_by)
    .bind(outcome)
    .bind(note)
    .execute(&mut *db)
    .await?;
    for (user_id, server_id) in senders {
        events::tell_person(db, user_id, Personal::ReportHandled { server_id }).await?;
    }
    Ok(())
}

async fn find_message(db: &mut PgConnection, id: Option<Uuid>) -> Result<Option<Message>> {
    let Some(id) = id else { return Ok(None) };
    Ok(messages::by_ids(db, &[id], None).await?.pop())
}

/// Deletes a message, but keeps what it takes to bring it back. Its reactions,
/// votes, answers, pin, quote and previews of links are gone for good.
async fn put_away(
    db: &mut PgConnection,
    server_id: Uuid,
    report_id: Uuid,
    message: &Message,
) -> Result<()> {
    let poll = polls::put_away(db, message.id).await?;
    let question = free_times::put_away(db, message.id).await?;
    let players = players::put_away(db, message.id).await?;
    let game_vote = game_votes::put_away(db, message.id).await?;
    let wall = wall::put_away(db, message.id).await?;
    // The report's own copy may be from before the last edit.
    sqlx::query(
        "INSERT INTO hidden_messages (message_id, report_id, body, emoji, roll, form, poll, free_times,
             players, game_vote, wall, new_version, version_lines, files)
         SELECT m.id, $2, m.body, m.emoji, m.roll, m.form, $3, $4, $5, $6, $7, m.new_version,
             (SELECT jsonb_agg(jsonb_build_object('id', l.id, 'body', l.body,
                     'new_version', l.new_version))
                 FROM messages l WHERE l.new_version->>'message_id' = m.id::text),
             coalesce((SELECT jsonb_agg(to_jsonb(f) || jsonb_build_object('words', w.words))
                 FROM files f LEFT JOIN picture_words w ON w.file_id = f.id
                 WHERE f.message_id = m.id), '[]')
         FROM messages m WHERE m.id = $1",
    )
    .bind(message.id)
    .bind(report_id)
    .bind(poll)
    .bind(question)
    .bind(players)
    .bind(game_vote)
    .bind(wall)
    .execute(&mut *db)
    .await?;
    messages::erase(db, server_id, message).await?;
    Ok(())
}

pub(super) enum HostHid {
    /// There was no message any more.
    Nothing,
    /// It was already hidden.
    Before,
    Now(Box<Message>),
}

/// For a report that only the host can read. If the message is already hidden because of another
/// report, it is held by this one from now on, so that no moderator can show it again. To them it
/// then looks as if it had been deleted.
pub(super) async fn hide_for_host(
    db: &mut PgConnection,
    server_id: Uuid,
    report_id: Uuid,
    message_id: Option<Uuid>,
) -> Result<HostHid> {
    let taken_over = sqlx::query("UPDATE hidden_messages SET report_id = $2 WHERE message_id = $1")
        .bind(message_id)
        .bind(report_id)
        .execute(&mut *db)
        .await?;
    if taken_over.rows_affected() > 0 {
        return Ok(HostHid::Before);
    }
    // A stream that is still running only has a title, and ends by itself.
    let message = find_message(db, message_id).await?;
    let message = message.filter(|m| !m.deleted && !(m.is_stream && m.stream_ended_at.is_none()));
    let Some(message) = message else { return Ok(HostHid::Nothing) };
    put_away(db, server_id, report_id, &message).await?;
    Ok(HostHid::Now(Box::new(message)))
}

/// What it takes to show a hidden message again.
#[derive(sqlx::FromRow)]
struct Kept {
    message_id: Uuid,
    body: String,
    emoji: Option<JsonValue>,
    roll: Option<JsonValue>,
    form: Option<JsonValue>,
    poll: Option<JsonValue>,
    free_times: Option<JsonValue>,
    players: Option<JsonValue>,
    game_vote: Option<JsonValue>,
    wall: Option<JsonValue>,
    new_version: Option<JsonValue>,
    version_lines: Option<JsonValue>,
    files: JsonValue,
}

/// Shows a hidden message again, as it was. Does nothing if its author is gone.
pub(super) async fn bring_back(
    app: &App,
    db: &mut PgConnection,
    server_id: Uuid,
    report_id: Uuid,
) -> Result<()> {
    let found: Option<Kept> = sqlx::query_as(
        "DELETE FROM hidden_messages WHERE report_id = $1
         RETURNING message_id, body, emoji, roll, form, poll, free_times, players, game_vote,
             wall, new_version, version_lines, files",
    )
    .bind(report_id)
    .fetch_optional(&mut *db)
    .await?;
    let Some(kept) = found else { return Ok(()) };
    let message_id = kept.message_id;
    let channel_id: Option<Uuid> = sqlx::query_scalar(
        "UPDATE messages SET body = $2, emoji = $3, roll = $4, form = $5, new_version = $6,
             deleted_at = NULL
         WHERE id = $1 AND author_id IS NOT NULL RETURNING channel_id",
    )
    .bind(message_id)
    .bind(&kept.body)
    .bind(kept.emoji)
    .bind(kept.roll)
    .bind(kept.form)
    .bind(&kept.new_version)
    .fetch_optional(&mut *db)
    .await?;
    let Some(channel_id) = channel_id else { return Ok(()) };
    // The name of a file mentions nobody.
    if kept.new_version.is_none() {
        messages::set_mentions(db, server_id, message_id, &kept.body).await?;
    }
    if let Some(poll) = kept.poll {
        polls::bring_back(db, message_id, poll).await?;
    }
    if let Some(question) = kept.free_times {
        free_times::bring_back(db, message_id, question).await?;
    }
    if let Some(ask) = kept.players {
        players::bring_back(db, message_id, ask).await?;
    }
    if let Some(vote) = kept.game_vote {
        game_votes::bring_back(db, message_id, vote).await?;
    }
    let files: Vec<(Uuid, bool)> = sqlx::query_as(
        "INSERT INTO files SELECT f.* FROM jsonb_populate_recordset(NULL::files, $1) f
         WHERE (f.gone_at IS NOT NULL
                 OR EXISTS (SELECT FROM report_files k WHERE k.file_id = f.id AND k.kept))
             -- Older versions don't come back without the newest.
             AND (f.replaced_at IS NULL OR EXISTS (
                 SELECT FROM jsonb_populate_recordset(NULL::files, $1) n
                 WHERE n.position = f.position AND n.replaced_at IS NULL
                     AND (n.gone_at IS NOT NULL OR EXISTS (
                         SELECT FROM report_files k WHERE k.file_id = n.id AND k.kept))))
         RETURNING id, gif_id IS NULL AND gone_at IS NULL",
    )
    .bind(&kept.files)
    .fetch_all(&mut *db)
    .await?;
    let all: Vec<Uuid> = files.iter().map(|(id, _)| *id).collect();
    // Whoever added the GIF may have deleted their account, and it could tell about them.
    sqlx::query(
        "UPDATE files f SET name = 'GIF.gif' WHERE id = ANY($1) AND gif_id IS NOT NULL
             AND NOT EXISTS (SELECT FROM gifs g WHERE g.id = f.gif_id)",
    )
    .bind(&all)
    .execute(&mut *db)
    .await?;
    picture_words::bring_back(db, &all, &kept.files).await?;
    if let Some(store) = &app.files {
        // A GIF of the server is still in its own place, unless someone removed it.
        let own: Vec<Uuid> = files.into_iter().filter(|(_, own)| *own).map(|(id, _)| id).collect();
        store.bring_back(db, &own).await?;
    }
    if let Some(wall) = kept.wall {
        wall::bring_back(db, &all, wall).await?;
    }
    incidents::message_changed(db, server_id, message_id).await?;
    let mut shown = vec![message_id];
    if let Some(lines) = &kept.version_lines {
        shown.extend(file_versions::bring_back(db, lines).await?);
    }
    for message in shown {
        events::emit(db, server_id, Event::MessageUpdated { channel: channel_id, message }).await?;
    }
    Ok(())
}

/// From here on, the message is a deleted one.
async fn drop_hidden(db: &mut PgConnection, report_id: Uuid) -> Result<()> {
    sqlx::query(
        "WITH gone AS (DELETE FROM hidden_messages WHERE report_id = $1 RETURNING message_id)
         DELETE FROM refused_quotes WHERE message_id IN (SELECT message_id FROM gone)",
    )
    .bind(report_id)
    .execute(db)
    .await?;
    Ok(())
}
